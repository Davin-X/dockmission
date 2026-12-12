# Contributing

Bug reports and pull requests are welcome. To report a security problem, follow
[SECURITY.md](SECURITY.md) instead of opening an issue.

## Build and test

You need macOS 14 or later and a full Xcode install (the Command Line Tools alone cannot build it).

```sh
scripts/make-cert.sh   # once per Mac: a local signing certificate, so permissions survive rebuilds
scripts/dev.sh         # runs the tests, builds Dockmission.app, and (re)starts it
```

## The rules that don't bend

- The only thing Dockmission sends over the network is the update check.
- Window pictures stay in memory and are never saved.

## Pull requests

- Branch from `main`, named like `fix/…`, `feature/…`, `docs/…` or `chore/…`.
- Keep one change per pull request, and add a test for new logic.
- `main` only changes through a pull request with the **release-build** check passing.
