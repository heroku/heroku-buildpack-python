#!/usr/bin/env bash

# Finds newly published Python patch versions that need building, by comparing the releases
# published on python.org against the buildpack's `LATEST_PYTHON_3_X` constants, and then checking
# which of the newer versions are missing an archive on S3. Outputs the versions needing a build
# as a JSON array on stdout (with progress output on stderr).
#
# Only versions newer than the constants are considered, so older patch versions are never
# backfilled, and new Python major versions are ignored until support for them is added manually.
#
# Used by the `check_python_versions.yml` GitHub Actions workflow. See `builds/README.md`.

set -euo pipefail
shopt -s inherit_errexit

BUILDPACK_DIR=$(cd "$(dirname "$(dirname "${BASH_SOURCE[0]}")")" && pwd)
source "${BUILDPACK_DIR}/lib/python_version.sh"

# The v2 API silently ignores any query parameters it doesn't support, so the response is filtered
# again below rather than trusting these filters. The anonymous rate limit is 100 requests/day.
RELEASES_API_URL="https://www.python.org/api/v2/downloads/release/?version=3&is_published=true&pre_release=false"
S3_BASE_URL="https://heroku-buildpack-python.s3.dualstack.us-east-1.amazonaws.com"

# Must be kept in sync with the stacks and architectures built by `build_python_runtime.yml`.
ARCHIVE_PLATFORMS=(
	"ubuntu-22.04-amd64"
	"ubuntu-24.04-amd64"
	"ubuntu-24.04-arm64"
	"ubuntu-26.04-amd64"
	"ubuntu-26.04-arm64"
)

# `--retry` also retries transient HTTP errors (such as 5xx responses), even without `--fail`.
CURL_OPTIONS=(--silent --show-error --connect-timeout 5 --max-time 30 --retry 5 --retry-max-time 120 --retry-connrefused)

function log() {
	echo "${1}" >&2
}

# Logs the result for a Python major version, also adding it to the GitHub Actions job summary.
function report() {
	log "${1}"
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
		echo "- ${1}" >>"${GITHUB_STEP_SUMMARY}"
	fi
}

log "Fetching the published Python releases from python.org..."
releases_json=$(curl --fail "${CURL_OPTIONS[@]}" "${RELEASES_API_URL}")

# Outputs the patch versions of published Python 3 final releases, one per line (e.g. `3.14.11`).
published_versions=$(
	jq --raw-output '
		.[]
		| select(.is_published == true and .pre_release == false)
		| .name
		| capture("^Python (?<version>3\\.[0-9]+\\.[0-9]+)$")
		| .version
	' <<<"${releases_json}" | sort --version-sort --unique
)

if [[ -z "${published_versions}" ]]; then
	log "Error: No Python releases were found in the python.org API response."
	exit 1
fi

# Outputs the HTTP status code of a HEAD request for the given URL.
function head_status() {
	curl --head "${CURL_OPTIONS[@]}" --output /dev/null --write-out '%{http_code}' "${1}"
}

versions_to_build=()

for ((minor = OLDEST_SUPPORTED_PYTHON_3_MINOR_VERSION; minor <= NEWEST_SUPPORTED_PYTHON_3_MINOR_VERSION; minor++)); do
	latest_var="LATEST_PYTHON_3_${minor}"
	latest_version="${!latest_var}"
	latest_patch="${latest_version##*.}"

	new_versions=()
	while IFS= read -r version; do
		if ((${version##*.} > latest_patch)); then
			new_versions+=("${version}")
		fi
	done < <(grep -E "^3\.${minor}\.[0-9]+$" <<<"${published_versions}" || true)

	if ((${#new_versions[@]} == 0)); then
		report "Python 3.${minor}: No versions newer than ${latest_version}"
		continue
	fi

	for version in "${new_versions[@]}"; do
		missing_platforms=()
		for platform in "${ARCHIVE_PLATFORMS[@]}"; do
			url="${S3_BASE_URL}/python-${version}-${platform}.tar.zst"
			status=$(head_status "${url}")
			case "${status}" in
				200) ;;
				# The bucket doesn't permit anonymous listing, so S3 returns 403 rather than 404
				# for objects that don't exist.
				403 | 404) missing_platforms+=("${platform}") ;;
				*)
					log "Error: Unexpected HTTP ${status} response when checking ${url}"
					exit 1
					;;
			esac
		done

		if ((${#missing_platforms[@]} == 0)); then
			report "Python 3.${minor}: ${version} is newer than ${latest_version} and already built"
		else
			report "Python 3.${minor}: ${version} is newer than ${latest_version} and needs building (missing: ${missing_platforms[*]})"
			versions_to_build+=("${version}")
		fi
	done
done

jq --null-input --compact-output '$ARGS.positional' --args "${versions_to_build[@]}"
