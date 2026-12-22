---
name: release
description: Publish a new Dockmission version (version bump, PR, signed DMG, GitHub release).
argument-hint: X.Y.Z
disable-model-invocation: true
---

Release Dockmission `$ARGUMENTS`. With no version given, ask for one. Stop on any failed step.

1. From an up-to-date, clean `main`, branch `chore/version-X.Y.Z`, set `version=` in `scripts/build-app.sh`, commit, open a PR.
2. After `release-build` passes, squash-merge and pull `main`.
3. Run `scripts/release.sh`. It tests, builds the universal DMG and writes its `.sha256`.
   If it prints "Do not publish this build", stop: users would have to grant permissions again.
4. Write the notes: What is new and fixed since the last tag (`git log vPREVIOUS..HEAD --oneline`).
   Copy the "First launch" section from the previous release (`gh release view --json body`).
5. Show the notes and ask before publishing. Then:
   `gh release create vX.Y.Z Dockmission-X.Y.Z.dmg --target main --title "Dockmission X.Y.Z" --latest --notes-file <file>`
   The DMG is the only asset.
6. Verify: `gh release list --limit 1` shows it as Latest, and the SHA-256 of the DMG downloaded from the release matches `Dockmission-X.Y.Z.dmg.sha256`.
