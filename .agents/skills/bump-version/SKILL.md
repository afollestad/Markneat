---
name: bump-version
description: Raise Markneat's version or build number in the Mac, iPhone, iPad, and Apple Watch apps and their extensions together, and check they match. Use when asked to bump the version or build number, set a new version, or ready the next TestFlight or App Store upload.
---

# Bump the version

`RELEASING.md` (Versioning, Publish gate) owns what the numbers mean, the commit's name, and what a push publishes.

1. Start with a clean tree on `main`, and pick the bump:
   - For a new version the user named, run `./scripts/bump-version.sh X.Y.Z`.
   - For a TestFlight upload or another build, with no new version named, run `./scripts/bump-version.sh --build`. It keeps the version because only a version's first build is sure to need a full beta review. Tell the user that a version the App Store has already approved takes no more builds, so they can name a new one instead.
   - For a new version they didn't name, suggest one from the commits since the last `Release Markneat` commit, and ask first. With no such commit, ask whether the current version has shipped yet: one that hasn't may need no bump.
2. If the script fails, it has put the old numbers back: fix the cause, then run it again.
3. Check that `git diff` shows only the numbers in `Resources/Info.plist`: the iOS and watch apps' plists are generated, and ignored by Git. Commit that file alone; a build number alone is `Raise the build number to N`.
4. Before pushing, run `gh variable get RELEASES_ENABLED -R afollestad/Markneat`. If it's `true` and origin has no tag for the version, the push publishes the Mac app: say so, and push only on the user's word. Never set the variable yourself.
5. For an upload, tell the user the iOS project is ready to archive.
