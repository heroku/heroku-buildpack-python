# Python Buildpack Binaries

The binaries for this buildpack are built on GitHub Actions, inside Docker containers based on the Heroku stack image.

## Automatic builds

The [Check for new Python versions](https://github.com/heroku/heroku-buildpack-python/actions/workflows/check_python_versions.yml) workflow runs every 15 minutes. It runs [`find_python_versions_to_build.sh`](find_python_versions_to_build.sh), which:

1. Fetches the published Python releases from the [python.org Downloads API](https://www.python.org/api/v2/downloads/release/?version=3&is_published=true&pre_release=false).
2. Finds any patch versions newer than the `LATEST_PYTHON_3_X` constants in [`lib/python_version.sh`](../lib/python_version.sh).
3. Checks which of those versions are missing an archive on S3, for any of the supported stacks and architectures.

Any versions with missing archives are then built and uploaded using the [Build and upload Python runtime](https://github.com/heroku/heroku-buildpack-python/actions/workflows/build_python_runtime.yml) workflow. If a build fails, it is retried on the next scheduled run.

Older patch versions are never backfilled, and new Python major versions are ignored until support for them has been added manually.

To check for new versions immediately (optionally as a dry run that skips uploading to S3), run the [Check for new Python versions](https://github.com/heroku/heroku-buildpack-python/actions/workflows/check_python_versions.yml) workflow manually via its "Run workflow" prompt.

## Manual builds

Users with suitable repository access can trigger builds manually (for example, for a new Python major version, or to rebuild an existing version) by:

1. Navigating to the [Build and upload Python runtime](https://github.com/heroku/heroku-buildpack-python/actions/workflows/build_python_runtime.yml) workflow.
2. Opening the "Run workflow" prompt.
3. Entering the desired Python version.
4. Optionally selecting a single stack via the "Stack version(s)" dropdown (defaults to building for all stacks).
5. Optionally checking the "Build archives but skip uploading to S3 (dry run)" checkbox (if testing).
6. Optionally checking the "Rebuild archives that already exist on S3" checkbox (otherwise any archives that already exist on S3 are skipped).
7. Clicking "Run workflow".
