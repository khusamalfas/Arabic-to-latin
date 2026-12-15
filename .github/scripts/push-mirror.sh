#!/usr/bin/env bash
# Push master and all tags to a read-only mirror (Codeberg, GitLab).
#
# Env: MIRROR_NAME  label for messages, e.g. GitLab (default Codeberg)
#      MIRROR_VARS  prefix of the GitHub settings, e.g. GITLAB (default CODEBERG)
#      MIRROR_REPO  owner/name, or group/subgroup/name ($MIRROR_VARS_REPO variable)
#      MIRROR_USER  username on that host           ($MIRROR_VARS_USER variable)
#      MIRROR_TOKEN token with write access to the repository ($MIRROR_VARS_TOKEN secret)
#      MIRROR_HOST  optional, default https://codeberg.org (tests point it elsewhere)
#      MIRROR_RETRY_DELAY optional, seconds between attempts, default 15 (then 30)
#
# Nothing configured -> notice and exit 0: the mirror simply isn't set up yet.
# Partly configured  -> fail: that is a mistake, not a choice.
# The mirror is overwritten on purpose (force push): it is read-only, GitHub is the source.
set -euo pipefail

HOST="${MIRROR_HOST:-https://codeberg.org}"
NAME="${MIRROR_NAME:-Codeberg}"
VARS="${MIRROR_VARS:-CODEBERG}"
REPO="${MIRROR_REPO:-}"
USER_NAME="${MIRROR_USER:-}"
TOKEN="${MIRROR_TOKEN:-}"

if [ -z "$REPO" ] && [ -z "$USER_NAME" ] && [ -z "$TOKEN" ]; then
	echo "::notice::$NAME mirror not configured (${VARS}_REPO, ${VARS}_USER, ${VARS}_TOKEN); skipped."
	exit 0
fi
missing=()
[ -n "$REPO" ] || missing+=("${VARS}_REPO")
[ -n "$USER_NAME" ] || missing+=("${VARS}_USER")
[ -n "$TOKEN" ] || missing+=("${VARS}_TOKEN")
if [ "${#missing[@]}" -gt 0 ]; then
	echo "::error::$NAME mirror is half configured; missing: ${missing[*]}"
	exit 1
fi
if ! [[ "$REPO" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$ ]] || [[ "$REPO" == *..* ]]; then
	echo "::error::${VARS}_REPO must look like owner/name, got '$REPO'"
	exit 1
fi

# The checkout must have full history and tags, or the mirror gets a truncated copy.
if [ "$(git rev-parse --is-shallow-repository)" = "true" ]; then
	echo "::error::shallow checkout; use actions/checkout with fetch-depth: 0"
	exit 1
fi
git rev-parse -q --verify refs/remotes/origin/master >/dev/null || git rev-parse -q --verify refs/heads/master >/dev/null \
	|| { echo "::error::no master branch in the checkout"; exit 1; }
SRC="$(git rev-parse -q --verify refs/remotes/origin/master || git rev-parse refs/heads/master)"

# Token goes through a credential helper reading the environment: never in the URL,
# the command line or an error message.
export MIRROR_USER="$USER_NAME" MIRROR_TOKEN="$TOKEN"
helper='!f() { echo "username=${MIRROR_USER}"; echo "password=${MIRROR_TOKEN}"; }; f'
url="$HOST/$REPO.git"

attempt=1
max=3
until timeout 120 git -c credential.helper= -c credential.helper="$helper" \
		-c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 \
		push --force --tags "$url" "$SRC:refs/heads/master"; do
	if [ "$attempt" -ge "$max" ]; then
		echo "::error::push to $url failed after $max attempts ($NAME down, token expired or revoked, no write access, or a protected branch refused the push)"
		exit 1
	fi
	sleep $((attempt * ${MIRROR_RETRY_DELAY:-15}))
	attempt=$((attempt + 1))
done
echo "Mirrored ${SRC:0:7} and all tags to $url"
