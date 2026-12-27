# Release a version

For maintainers.

Releases are signed with a key that only the owner has. Its public half is [release-key.pub](../release-key.pub).

Still to do:

- In the repository's settings, turn on private vulnerability reporting. [SECURITY.md](../SECURITY.md) relies on it.
- To publish on npm, remove `"private": true` from `sdk/package.json` and add `repository`, so that the links in its README work.

## Every release

1. Set the version in `sdk/package.json` and update [CHANGELOG.md](../CHANGELOG.md), the links to the release, and the file names in both guides.
2. Build and sign. The files end up in `agent/dist/`:

   ```bash
   npm ci
   npm pack -w sdk
   (cd agent && SIGNING_KEY=~/.ssh/hostvitals-release ./release.sh 0.1.0)
   ```

3. Test exactly those files:

   ```bash
   npm run test:e2e
   npm run test:sdk:e2e
   npm run test:guide
   npm run test:guide:web
   ```

4. Push, and wait for CI to pass. Then tag that commit, such as `v0.1.0`, and attach every file in `agent/dist/` to a GitHub release.
