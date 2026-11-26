# Suna: A Specialized Solver for Sparse Moment-SoS Relaxations

> Suna aims to be a feature-complete solver for global polynomial optimization.

At the moment it solves Moment-SoS relaxations of large, sparse polynomial optimization problems of low degree.
It achieves its scalability by exploiting the structure of such problems directly.
At its core lies a standard interior-point method (IPM) for SDPs in which the most demandings steps are replaced by highly specialized shortcuts which results in lower RAM usage and performance improvements over comparable approaches while retaining advantages of second-order IPMs over first-order methods.
Suna cannot solve arbitrary SDPs.
It works directly on the polynomial formulation (e.g. as AMPL `.nl` files or AC optimal power flow problems in MATPOWER `.m` format).

> [!WARNING]
> Suna is under very active development and has to be considered an early proof-of-concept.
> For example, it currently only works on AC-OPF problems in MATPOWER format and exposes minimal configuration.
> There is also no way of checking its results for now (e.g. no SoS certificates or moment data can be returned).
> This is all going to change soon.

## Installation

Prebuilt binaries are published on [GitHub Releases](https://github.com/lcwllmr/Suna/releases) and installed into `~/.local/bin` with automatic platform detection and SHA-256 checksum verification.

For **Linux** (x86_64 and aarch64) and **Mac** (Apple Silicon and x86_64):

```sh
curl -fsSL https://lcwllmr.github.io/Suna/install.sh | sh
```

For Windows (x86_64 and Windows for ARM)

```powershell
irm https://lcwllmr.github.io/Suna/install.ps1 | iex
```

If `~/.local/bin` is not already in your `PATH`, the installer will print the exact command to add it for your shell or Windows User `PATH`.

You can customize the installation with environment variables (or CLI flags/parameters when running the script directly):

- `SUNA_VERSION` (e.g., `v0.1.0` or `0.1.0`) — install a specific release version instead of the latest release.
- `SUNA_INSTALL_DIR` — override the default `~/.local/bin` installation directory.

## Usage

Once installed, you can use Suna from the terminal.
Currently the interface supports the following options

```
$ suna --help

Suna 0.1.0 by Luca Wellmeier
Specialized Interior-Point Solver for Sparse Moment-SoS Relaxations

Usage: suna [OPTIONS] <CASE_PATH>

Arguments:
  <CASE_PATH>  Path to PGLib-OPF / MATPOWER `.m` case file

Options:
      --gap-tol <F64>      Relative optimality gap tolerance [default: 5e-8]
      --feas-tol <F64>     Relative primal/dual feasibility tolerance [default: 5e-8]
      --max-iters <USIZE>  Maximum iterations [default: 200]
      --threads <USIZE>    Number of parallel Rayon worker threads (0 = automatic) [default: 4]
      --export[=<PATH>]    Export SDP as CBF file [default: <case>.cbf]
  -h, --help               Print help
  -V, --version            Print version
```

Solving a MATPOWER AC optimal power flow problem (e.g. from [Power Grid Lib](https://github.com/power-grid-lib/pglib-opf)) is as simple as:

```
$ suna ./pglib_opf_case14_ieee.m

Suna 0.1.0 by Luca Wellmeier

Reading MATPOWER AC-OPF problem from: ./pglib_opf_case14_ieee.m... done in 0.2 ms.
  | Buses / Gens / Branches   : 14 / 5 / 20
  | Ref buses / Shunt buses   : [1] / 1
  | Transformers / Thermal    : 3 / 20 rated branches
  | Total load (base 100 MVA) : Pd = 259.00 MW, Qd = 73.50 MVAr

Building polynomial optimization problem... done in 0.4 ms.
  | Decision variables (n)    : 38
  | Constraints (m)           : 147  (115 ineq, 32 eq)
  |   Inequalities by deg     : deg 2: 75, deg 4: 40
  |   Equalities by deg       : deg 1: 4, deg 2: 28
  | Objective                 : minimize, deg 1
  | Max degree                : 4

Computing sparsity pattern...
  - Building correlative sparsity pattern... done in 0.7 ms.
  - Decomposing further via term sparsity... done in 2.6 ms.
  | Cliques                   : 22  (max/avg size: 6 / 3.6)

Preparing Moment-SoS relaxation...
  - Assembling SDP relaxation... done in 1.4 ms.
  - Running presolver and facial reduction... done in 9.4 ms.
  | Relaxation order          : 2
  | Affine constraints        : 717  (23.2% reduced)
  | PSD blocks                : 198  (dim min/avg/max: 2 / 5.8 / 19)
  | Linear variables          : 118

Launching interior-point solver...
  iter          pobj          dobj     pfeas     dfeas       gap        mu   pstep   dstep
  ----------------------------------------------------------------------------------------
     1  -9.77251e+03  -1.68152e+04  2.23e+00  6.41e+00  2.65e-01  5.16e+00  0.7826  0.7826
     2  -9.43299e+02  -1.83285e+03  2.82e-01  8.13e-01  3.20e-01  2.39e+00  0.9676  0.9676
     3  -1.05690e+03  -1.60215e+03  1.72e-01  4.95e-01  2.05e-01  1.08e+00  0.9995  0.9995
     4  -3.41032e+02  -5.32273e+02  6.03e-02  1.74e-01  2.19e-01  3.37e-01  1.0000  1.0000
     5  +7.00991e+02  +5.96350e+02  3.31e-02  9.53e-02  8.06e-02  1.04e-01  0.9998  0.9998
     6  +1.03949e+03  +9.67648e+02  2.28e-02  6.57e-02  3.58e-02  6.13e-02  0.6348  0.6348
     7  +1.58574e+03  +1.55495e+03  9.84e-03  2.84e-02  9.80e-03  2.19e-02  1.0000  1.0000
     8  +1.86412e+03  +1.84837e+03  5.05e-03  1.46e-02  4.24e-03  1.06e-02  0.8794  0.8794
     9  +2.02421e+03  +2.01701e+03  2.31e-03  6.66e-03  1.78e-03  4.78e-03  1.0000  1.0000
    10  +2.14392e+03  +2.14221e+03  5.48e-04  1.58e-03  4.00e-04  1.19e-03  1.0000  1.0000
    11  +2.16322e+03  +2.16250e+03  2.32e-04  6.69e-04  1.67e-04  5.52e-04  0.9778  0.9778
    12  +2.17302e+03  +2.17272e+03  9.76e-05  2.81e-04  7.01e-05  2.38e-04  1.0000  1.0000
    13  +2.17592e+03  +2.17579e+03  4.15e-05  1.20e-04  2.98e-05  1.01e-04  1.0000  1.0000
    14  +2.17772e+03  +2.17769e+03  8.80e-06  2.53e-05  6.30e-06  2.16e-05  1.0000  1.0000
    15  +2.17795e+03  +2.17794e+03  3.34e-06  9.63e-06  2.40e-06  8.20e-06  1.0000  1.0000
    16  +2.17804e+03  +2.17804e+03  9.96e-07  2.87e-06  7.20e-07  2.44e-06  0.7639  0.7639
    17  +2.17807e+03  +2.17807e+03  3.47e-07  9.98e-07  2.49e-07  8.51e-07  1.0000  1.0000
    18  +2.17808e+03  +2.17808e+03  8.60e-08  2.48e-07  5.76e-08  2.11e-07  0.7801  0.7801
    19  +2.17808e+03  +2.17808e+03  2.51e-08  4.18e-08  4.55e-08  5.72e-08  1.0000  1.0000
  ----------------------------------------------------------------------------------------
  | Status                    : optimal  (19 iterations in 109.3 ms)
  | Primal / Dual             : 2,178.079601 / 2,178.079402  (gap = 4.55e-08)
  | Feasibility               : pfeas = 2.51e-08, dfeas = 4.18e-08
  | Total wall time           : 126.4 ms
```
