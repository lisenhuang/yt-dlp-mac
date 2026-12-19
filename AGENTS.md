# Local verification before pushing or merging

Before pushing changes or merging into `main`, run the relevant checks locally
on the exact changes you intend to publish. Fix failures and rerun affected
checks first. If a required check cannot run, report the blocker before
proceeding. Passing checks does not grant permission to push or merge.

Choose the smallest set of checks that covers the change.

- **Swift changes** — Build the app incrementally in Release with the same
  settings as [Build & Release](.github/workflows/build.yml). Run the affected
  tests using the filter below. For shared code or
  changes where the impact is unclear, run the whole unit test target.
- **Archive or packaging changes** — Run the affected workflow commands locally
  in a temporary directory. Verify the resulting image with `hdiutil verify`.
- **Workflow changes** — Validate the YAML and exercise changed shell steps
  locally. Stub publication commands such as `gh release create` so a local
  check cannot publish a release.
- **Documentation only** — Check the diff, links and any changed commands.
  Skip the app build unless the change affects it.

Run `git diff --check` against the intended base. Report which checks passed
and which were skipped. After an authorized push or merge, verify GitHub
Actions for the exact commit. Release publication runs only on pushes to
`main`. The workflow builds and packages the app but does not run unit tests.

## Local commands

Run from the repository root. Keep the same Derived Data location between
builds so Xcode can reuse unchanged work.

```sh
xcodebuild -scheme ytdlmc -configuration Release -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=NO build

xcodebuild -scheme ytdlmc -configuration Debug -destination 'platform=macOS' \
  test -only-testing:ytdlmcTests
```

For a single test, replace the last option with, for example,
`'-only-testing:ytdlmcTests/ytdlmcTests/explicitCookieChoiceSurvivesRelaunch()'`.
Keep the parentheses for Swift Testing and check that the expected tests
actually ran. Xcode can report success when a filter matches zero tests.
The live installer test requires `TEST_RUNNER_TEST_DENO_INSTALL=1`.
