# Code signing with SignPath

Release builds (tags `v*`) can sign `HebFix.exe` and the installer through
[SignPath Foundation](https://signpath.org) (free for open source). Until the settings below exist,
the workflow builds everything unsigned and skips the signing steps.

## How a signed release is built
1. `build/build-exe.ps1` compiles `out/exe/HebFix.exe` and copies the data files next to it.
2. The folder is uploaded as the artifact `HebFix-exe-unsigned`, and a signing request is sent with the
   artifact configuration `exe` ([signing/exe.xml](../signing/exe.xml)). An approver approves it in SignPath.
3. `build/build-setup.ps1` builds the installer from the **signed** EXE.
4. The installer is uploaded as `HebFix-setup-unsigned` and signed with the configuration `setup`
   ([signing/setup.xml](../signing/setup.xml)). An approver approves it too.
5. The release job attaches the signed installer, the ZIP and `SHA256SUMS.txt`.

Each request waits up to an hour for approval; after that the run fails and can be re-run.

## One-time setup (after SignPath Foundation accepts the project)
In SignPath:
1. Add the predefined trusted build system **GitHub.com** to the organization and link it to the project.
2. Install the [SignPath GitHub App](https://github.com/apps/signpath) on `AH-smart-tools/HebFix`.
3. In the project (slug, e.g. `HebFix`), add two artifact configurations with the slugs **`exe`** and
   **`setup`**, with the contents of `signing/exe.xml` and `signing/setup.xml`.
4. Note the signing policy slug (SignPath Foundation usually creates `release-signing`), and create a
   CI user with submitter rights on it. Copy its API token.

In GitHub, Settings > Secrets and variables > Actions:
- Secret `SIGNPATH_API_TOKEN`: the CI user's API token.
- Variables `SIGNPATH_ORGANIZATION_ID`, `SIGNPATH_PROJECT_SLUG`, `SIGNPATH_SIGNING_POLICY_SLUG`.

Then push a tag such as `v1.4.0` and approve the two signing requests in SignPath.

## Rules to keep (SignPath Foundation conditions)
- Product name in the files is `HebFix` and the product version is the tag version; the artifact
  configurations enforce both.
- Only code from this repository is signed. Everyone with access uses MFA on GitHub and SignPath.
- The "Code signing policy" section in README.md must stay, with the team roles and the privacy statement.
