#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Independent checker for PARI/GP ECPP primality certificates (primecert).
#
# Reads a certificate written by gp/ecpp.gp (checkpoint_B.gp or ECPP_full.gp,
# content "C = [[N, t, s, a, [x, y]], ...];") and checks every link with plain
# integer arithmetic, without PARI. Uses gmpy2 for speed when it is installed.
#
# Conditions checked for each link [N, t, s, a, [x, y]] (see ??primecert):
#   N > 1, gcd(N, 6) = 1, t^2 < 4N, s > 0, s divides m = N + 1 - t,
#   q = m / s > (N^(1/4) + 1)^2, q equals the N of the next link,
#   E: y^2 = x^3 + a*x + b mod N with b = y^2 - x^3 - a*x and
#   gcd(4a^3 + 27b^2, N) = 1, s*P != O and q*(s*P) = O modulo every prime
#   factor of N. The q of the last link must be a prime < 2^64
#   (deterministic Miller-Rabin); otherwise the certificate is partial.
#
# Point arithmetic uses Jacobian coordinates without inversions. Modulo any
# prime factor p of N these formulas give either the correct point or the
# all-zero triple (0:0:0), and (0:0:0) stays (0:0:0) afterwards. The final
# tests gcd(Z(sP), N) = 1, Z(q*sP) = 0 mod N and gcd(Y(q*sP), N) = 1 therefore
# reject every computation that went wrong modulo some p.
#
# Usage:  python3 tools/ecpp_verify.py [certificate] [--n N_FILE] [--jobs K] [--prp]
# A report is written next to the certificate as <certificate>_verification.txt.

import argparse
import math
import multiprocessing as mp
import os
import platform
import re
import sys
import time

if hasattr(sys, "set_int_max_str_digits"):
    sys.set_int_max_str_digits(0)

try:
    import gmpy2
    from gmpy2 import mpz
    HAVE_GMPY2 = True
except ImportError:
    gmpy2 = None
    mpz = int
    HAVE_GMPY2 = False

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TWO64 = 1 << 64
MR_BASES_64 = (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37)  # exact below 3.3e24


def gcd(a, b):
    return gmpy2.gcd(a, b) if HAVE_GMPY2 else math.gcd(a, b)


def invert(a, n):
    """Inverse of a mod n, or None if gcd(a, n) != 1."""
    if gcd(a, n) != 1:
        return None
    return gmpy2.invert(a, n) if HAVE_GMPY2 else pow(a, -1, n)


def is_strong_prp(n, bases):
    """Miller-Rabin test of odd n > 3 for the given bases."""
    d, r = n - 1, 0
    while d % 2 == 0:
        d //= 2
        r += 1
    for a in bases:
        x = pow(mpz(a), d, n)
        if x == 1 or x == n - 1:
            continue
        for _ in range(r - 1):
            x = x * x % n
            if x == n - 1:
                break
        else:
            return False
    return True


def is_prime_below_2_64(n):
    """Deterministic primality test, valid for n < 3.3e24 (so for n < 2^64)."""
    if n < 2:
        return False
    for p in MR_BASES_64:
        if n % p == 0:
            return n == p
    return is_strong_prp(n, MR_BASES_64)


def ec_dbl(X, Y, Z, a, N):
    """2*(X:Y:Z) on y^2 = x^3 + a*x + b, Jacobian coordinates."""
    XX = X * X % N
    YY = Y * Y % N
    YYYY = YY * YY % N
    S = 4 * X * YY % N
    M = 3 * XX
    if a:
        ZZ = Z * Z % N
        M += a * (ZZ * ZZ % N)
    M %= N
    X3 = (M * M - 2 * S) % N
    Y3 = (M * (S - X3) - 8 * YYYY) % N
    Z3 = 2 * Y * Z % N
    return X3, Y3, Z3


def ec_add_affine(X1, Y1, Z1, x2, y2, N):
    """(X1:Y1:Z1) + (x2, y2), general Jacobian addition with Z2 = 1."""
    Z1Z1 = Z1 * Z1 % N
    U2 = x2 * Z1Z1 % N
    S2 = y2 * Z1 % N * Z1Z1 % N
    H = (U2 - X1) % N
    R = (S2 - Y1) % N
    HH = H * H % N
    HHH = H * HH % N
    V = X1 * HH % N
    X3 = (R * R - HHH - 2 * V) % N
    Y3 = (R * (V - X3) - Y1 * HHH) % N
    Z3 = Z1 * H % N
    return X3, Y3, Z3


def ec_mul(k, x, y, a, N):
    """k*(x, y) for k >= 1, left-to-right double-and-add; Jacobian result."""
    X, Y, Z = x, y, mpz(1)
    for bit in bin(k)[3:]:
        X, Y, Z = ec_dbl(X, Y, Z, a, N)
        if bit == "1":
            X, Y, Z = ec_add_affine(X, Y, Z, x, y, N)
    return X, Y, Z


def check_link(job):
    """Check one link. Returns (index, ok, message, q, seconds)."""
    idx, N, t, s, a, x, y = job
    t0 = time.perf_counter()

    def result(ok, msg, q=None):
        return idx, ok, msg, q, time.perf_counter() - t0

    if N <= 1:
        return result(False, "N > 1 fails")
    if gcd(N, 6) != 1:
        return result(False, "N is divisible by 2 or 3")
    if t * t >= 4 * N:
        return result(False, "t^2 < 4N fails")
    if s <= 0:
        return result(False, "s is not positive")
    m = N + 1 - t
    if m <= 0 or m % s != 0:
        return result(False, "s does not divide m = N + 1 - t")
    q = m // s
    # q > (N^(1/4) + 1)^2  <=>  (sqrt(q) - 1)^4 > N  <=>  L > 4 sqrt(q) (q + 1)
    # with L = q^2 + 6q + 1 - N; squared for an exact integer test.
    L = q * q + 6 * q + 1 - N
    if not (L > 0 and L * L > 16 * q * (q + 1) ** 2):
        return result(False, "q > (N^(1/4) + 1)^2 fails")
    a, x, y = a % N, x % N, y % N
    b = (y * y - x * x % N * x - a * x) % N
    if gcd((4 * (a * a % N) * a + 27 * b * b) % N, N) != 1:
        return result(False, "curve is singular: 4a^3 + 27b^2 is not coprime to N")
    X, Y, Z = ec_mul(s, x, y, a, N)
    zi = invert(Z, N)
    if zi is None:
        return result(False, "s*P is the point at infinity modulo a prime factor (or the computation broke down)")
    zi2 = zi * zi % N
    xq, yq = X * zi2 % N, Y * zi2 % N * zi % N
    X, Y, Z = ec_mul(q, xq, yq, a, N)
    if Z % N != 0:
        return result(False, "q*(s*P) is not the point at infinity")
    if gcd(Y, N) != 1:
        return result(False, "q*(s*P) computation broke down modulo a prime factor")
    return result(True, "", q)


def parse_certificate(text):
    """Return an int (certificate N < 2^64) or a list of 6-tuples."""
    body = text.strip()
    if body.startswith("C"):
        head, sep, rest = body.partition("=")
        if not sep or head.strip() != "C":
            raise ValueError("file is not of the form 'C = ...;'")
        body = rest.strip()
    body = body.rstrip(";").strip()
    if re.fullmatch(r"-?\d+", body):
        return mpz(body)
    if not (body.startswith("[") and body.endswith("]")):
        raise ValueError("no certificate vector found")
    inner = body[1:-1]
    num = r"(-?\d+)"
    entry_re = re.compile(r"\[\s*" + r"\s*,\s*".join([num] * 4)
                          + r"\s*,\s*\[\s*" + num + r"\s*,\s*" + num + r"\s*\]\s*\]")
    sep_re = re.compile(r"\s*,\s*")
    entries, pos = [], 0
    for em in entry_re.finditer(inner):
        gap = inner[pos:em.start()]
        if (entries and not sep_re.fullmatch(gap)) or (not entries and gap.strip()):
            raise ValueError("unexpected content near character %d" % (pos + 1))
        entries.append(tuple(mpz(g) for g in em.groups()))
        pos = em.end()
    if inner[pos:].strip() or not entries:
        raise ValueError("unexpected content near character %d" % (pos + 1))
    return entries


def bits(n):
    return int(n).bit_length()


def main():
    ap = argparse.ArgumentParser(
        description="Verify a PARI/GP ECPP certificate without using PARI.")
    ap.add_argument("certificate", nargs="?", default=os.path.join(ROOT, "work", "ECPP_full.gp"),
                    help="certificate file (default: work/ECPP_full.gp)")
    ap.add_argument("--n", dest="nfile", default=None,
                    help="file with the number N (default: data/N_17637.txt, if present)")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) // 2),
                    help="number of links checked at the same time (processes)")
    ap.add_argument("--prp", action="store_true",
                    help="for a partial certificate, also run Miller-Rabin (bases 2, 3) on the last number")
    args = ap.parse_args()

    out_lines = []

    def say(line=""):
        print(line, flush=True)
        out_lines.append(line)

    cert_path = os.path.abspath(args.certificate)
    if not os.path.isfile(cert_path):
        print("Certificate file not found: " + cert_path)
        return 2
    nfile = args.nfile
    if nfile is not None and not os.path.isfile(nfile):
        print("N file not found: " + os.path.abspath(nfile))
        return 2
    if nfile is None:
        guess = os.path.join(ROOT, "data", "N_17637.txt")
        nfile = guess if os.path.exists(guess) else None

    t_start = time.time()
    say("ECPP certificate verifier (does not use PARI)")
    say("Date: %s | Python %s | gmpy2: %s | processes: %d" % (
        time.strftime("%Y-%m-%d %H:%M:%S"), platform.python_version(),
        gmpy2.version() if HAVE_GMPY2 else "not installed (slow mode)", args.jobs))
    say("Certificate: %s (%d bytes)" % (cert_path, os.path.getsize(cert_path)))

    try:
        with open(cert_path, "r", encoding="ascii") as f:
            cert = parse_certificate(f.read())
    except (ValueError, UnicodeDecodeError) as exc:
        say("ERROR: cannot read the certificate (incomplete or damaged file): %s" % exc)
        say("RESULT: INVALID.")
        return 1

    N_ref = None
    if nfile:
        with open(nfile, "r", encoding="ascii") as f:
            N_ref = mpz(f.read().strip())
        say("N file: %s (%d digits, %d bits)" % (os.path.abspath(nfile), len(str(N_ref)), bits(N_ref)))
    else:
        say("N file: not given; the first number of the chain is taken as N")

    errors = []
    if not isinstance(cert, list):
        say("The certificate is a single integer (N < 2^64 form).")
        if N_ref is not None and cert != N_ref:
            errors.append("the number in the certificate is not N")
        if cert >= TWO64 or not is_prime_below_2_64(cert):
            errors.append("the number is not a prime below 2^64")
        verdict_ok, partial = not errors, False
        last_q = cert
    else:
        n_links = len(cert)
        N1 = cert[0][0]
        say("Links: %d | first number: %d digits, %d bits" % (n_links, len(str(N1)), bits(N1)))
        if N_ref is not None and N1 != N_ref:
            errors.append("the first number of the chain is not the number in the N file")
        say()
        jobs = [(i,) + tuple(e) for i, e in enumerate(cert)]
        qs = [None] * n_links
        done = 0
        if args.jobs > 1 and n_links > 1:
            pool = mp.Pool(args.jobs)
            iterator = pool.imap_unordered(check_link, jobs, chunksize=1)
        else:
            pool = None
            iterator = map(check_link, jobs)
        try:
            for idx, ok, msg, q, secs in iterator:
                done += 1
                Ni, si = cert[idx][0], cert[idx][2]
                if ok:
                    qs[idx] = q
                    say("[%d/%d] link %d: %d bits, s %d bits: ok (%.1f s)" % (
                        done, n_links, idx + 1, bits(Ni), bits(si), secs))
                else:
                    errors.append("link %d: %s" % (idx + 1, msg))
                    say("[%d/%d] link %d: %d bits: ERROR: %s" % (done, n_links, idx + 1, bits(Ni), msg))
        finally:
            if pool is not None:
                pool.close()
                pool.join()
        for i in range(n_links - 1):
            if qs[i] is not None and qs[i] != cert[i + 1][0]:
                errors.append("link %d: q is not the N of the next link (broken chain)" % (i + 1))
        last_q = qs[-1]
        partial = False
        if last_q is not None:
            if last_q < TWO64:
                if not is_prime_below_2_64(last_q):
                    errors.append("last number q = %d is not prime" % last_q)
            else:
                partial = True
        verdict_ok = not errors

    say()
    for e in errors:
        say("ERROR: " + e)
    if verdict_ok and not partial:
        say("Last number q = %d: below 2^64, prime (exact Miller-Rabin)." % last_q)
        say("RESULT: VALID. N is prime; the certificate was verified independently of PARI.")
    elif verdict_ok and partial:
        say("Last number q: %d bits, above 2^64: PARTIAL certificate." % bits(last_q))
        if args.prp:
            t0 = time.time()
            prp = is_strong_prp(last_q, (2, 3))
            say("Miller-Rabin (bases 2, 3) on the last number: %s (%.0f s)" % (
                "probable prime" if prp else "COMPOSITE", time.time() - t0))
            if not prp:
                verdict_ok = False
                say("ERROR: the last number is composite; this chain cannot prove N.")
        if verdict_ok:
            say("RESULT: PARTIAL CHAIN VALID. The primality of N depends on the primality "
                "of the last number; this is not a proof yet.")
        else:
            say("RESULT: INVALID.")
    else:
        say("RESULT: INVALID.")
    say("Total time: %.1f s" % (time.time() - t_start))

    report = os.path.splitext(cert_path)[0] + "_verification.txt"
    with open(report, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(out_lines) + "\n")
    print("Report: " + report)
    return 0 if verdict_ok else 1


if __name__ == "__main__":
    mp.freeze_support()
    sys.exit(main())
