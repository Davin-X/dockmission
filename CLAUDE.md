# Dockmission

- `bash scripts/dev.sh` tests, builds and restarts the app. Log: `~/Library/Logs/Dockmission.log`.
- Plain `swift` commands need `. scripts/xcode-env.sh` first; the other scripts source it themselves.
- Run one Swift build at a time: parallel builds on the external SSD stall for many minutes.
- `main` changes only through a pull request with the `release-build` check passing.
- To release, use the `/release` skill.
