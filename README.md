# pdf-editor-releases
Installers and update feed for PDF Editor


## Making a release

1. Set the version and the release notes in the source repository, and note the full commit SHA.
2. Actions > Release > Run workflow, on `main`, with the version and that SHA. It tests, builds and
   signs for macOS, Windows and Linux, and leaves a draft release here.
3. Publish the draft as Latest once every job is green and `latest.json` is attached. Installed
   copies then see the update within a day.

`setup-release.sh` stores the signing keys once, in the `release` environment. The source isn't in
this repository, but the build logs are public.
