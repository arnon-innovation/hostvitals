# Release a version

For maintainers.

## Before the first release

1. Create the public repository, push, and see that CI passes. CI has never run on GitHub yet.
2. In the repository's settings, turn on private vulnerability reporting. [SECURITY.md](../SECURITY.md) relies on it.
3. Create the key that signs releases, give it a passphrase, and keep a copy offline:

   ```bash
   ssh-keygen -t ed25519 -C hostvitals-release -f ~/.ssh/hostvitals-release
   ```

4. Commit its public half, which users need to check a release:

   ```bash
   echo "hostvitals $(cat ~/.ssh/hostvitals-release.pub)" > release-key.pub
   ```

   Then add this command to [agent/README.md](../agent/README.md), in place of the sentence about `SHA256SUMS.sig`:

   ```bash
   ssh-keygen -Y verify -f release-key.pub -I hostvitals -n hostvitals-agent -s SHA256SUMS.sig < SHA256SUMS
   ```

5. To publish on npm, remove `"private": true` from `sdk/package.json` and add `repository`, so that the links in its README work.
6. Try the agent on a real x86-64 server.

## Every release

1. Set the version in `sdk/package.json` and update [CHANGELOG.md](../CHANGELOG.md) and the file names in both guides.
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
   ```

4. Tag the commit and attach every file in `agent/dist/` to the release.
