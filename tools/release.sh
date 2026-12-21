#!/usr/bin/env bash
# Prepares a registry update for one cpp-client release and, unless it is a dry run, opens a pull request with it.
#
#   tools/release.sh <tag>            e.g. split-client-side-v0.2.0 (a refs/tags/ prefix is accepted)
#
# Every split-<product>-v<x.y.z> tag on the tag's commit is released together, so the runs started by the tags of
# one release (commons and products are tagged on the same commit) prepare the same change; the first one opens the
# pull request and the others find its branch and stop.
#
# Environment:
#   VCPKG_ROOT           vcpkg checkout (full history; the consumer test uses it as the default registry)  required
#   PORT_VERSION         port-version for a port-only fix of an already published version                 default 0
#   DRY_RUN              true: generate and test, push nothing; when the registry already has the release,
#                        test the registry as it is                                                         default true
#   SETTLE_SECONDS       wait before resolving the tags, so every tag of a release has been pushed          default 0
#   GITHUB_WAIT_MINUTES  how long to wait for the commit to reach github.com/splitio/cpp-client             default 30
#   HC_TOKEN             Harness Code token: read cpp-client, push the branch, open the pull request        needed unless DRY_RUN
#   CXX_STANDARD         C++ standard of the consumer test                                                  default 20
#   WORK_DIR             scratch directory                                                                  default <registry>/work
set -euo pipefail

ACCOUNT=l7B_kbSEQD2wjrM7PShm5w
ORG=PROD
PROJECT=Harness_Split
HC_GIT="https://git0.harness.io/${ACCOUNT}/${ORG}/${PROJECT}"
CPP_CLIENT_URL="${HC_GIT}/cpp-client.git"
REGISTRY_REPO=split-vcpkg-registry
REGISTRY_URL="${HC_GIT}/${REGISTRY_REPO}.git"
CODE_API="https://harness0.harness.io/gateway/code/api/v1/repos/${ACCOUNT}/${ORG}/${PROJECT}/${REGISTRY_REPO}/+"
GITHUB_REPO=splitio/cpp-client
TAG_RE='^split-(commons|client-side|server-side)-v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'

PORT_VERSION="${PORT_VERSION:-0}"
DRY_RUN="${DRY_RUN:-true}"
SETTLE_SECONDS="${SETTLE_SECONDS:-0}"
GITHUB_WAIT_MINUTES="${GITHUB_WAIT_MINUTES:-30}"
export CXX_STANDARD="${CXX_STANDARD:-20}"

registry_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="${WORK_DIR:-${registry_dir}/work}"
: "${VCPKG_ROOT:?set VCPKG_ROOT to a vcpkg checkout}"
export VCPKG_ROOT
vcpkg="${VCPKG_ROOT}/vcpkg"

section() { printf '\n=== %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# The token reaches git through a credential helper, never through a URL or the git config on disk.
git_hc() {
    if [[ -n "${HC_TOKEN:-}" ]]; then
        export HC_TOKEN
        git -c credential.helper= -c 'credential.helper=!f() { echo username=token; echo "password=${HC_TOKEN}"; }; f' "$@"
    else
        git "$@"
    fi
}

tag="${1:?usage: tools/release.sh <tag>}"
tag="${tag#refs/tags/}"
[[ "$tag" =~ $TAG_RE ]] || fail "not a release tag: $tag (expected split-<commons|client-side|server-side>-v<x.y.z>)"
[[ "$PORT_VERSION" =~ ^[0-9]+$ ]] || fail "PORT_VERSION must be a non-negative integer, got $PORT_VERSION"
[[ "$DRY_RUN" == true || "$DRY_RUN" == false ]] || fail "DRY_RUN must be true or false, got $DRY_RUN"
[[ "$DRY_RUN" == true || -n "${HC_TOKEN:-}" ]] || fail "HC_TOKEN is needed to push the branch and open the pull request"
rm -rf "$work"
mkdir -p "$work"

if (( SETTLE_SECONDS > 0 )); then
    section "Waiting ${SETTLE_SECONDS}s for the rest of the release tags"
    sleep "$SETTLE_SECONDS"
fi

section "Resolving $tag"
# Annotated tags are listed twice; the ^{} line carries the commit.
git_hc ls-remote --tags "$CPP_CLIENT_URL" 'refs/tags/split-*' |
    awk '{ ref = $2; sub("^refs/tags/", "", ref)
           if (ref ~ /\^\{\}$/) { sub(/\^\{\}$/, "", ref); peeled[ref] = $1 } else { direct[ref] = $1 } }
         END { for (r in direct) print ((r in peeled) ? peeled[r] : direct[r]), r }' | sort -k2 >"$work/tags"
commit="$(awk -v t="$tag" '$2 == t { print $1 }' "$work/tags")"
[[ -n "$commit" ]] || fail "$tag does not exist in cpp-client"
mapfile -t release_tags < <(awk -v c="$commit" '$1 == c { print $2 }' "$work/tags" | grep -E "$TAG_RE")
echo "commit:       $commit"
echo "release tags: ${release_tags[*]}"

section "Fetching cpp-client at $commit"
git init -q "$work/cpp-client"
git_hc -C "$work/cpp-client" fetch -q --depth 1 "$CPP_CLIENT_URL" "refs/tags/${tag}"
[[ "$(git -C "$work/cpp-client" rev-parse 'FETCH_HEAD^{commit}')" == "$commit" ]] || fail "fetched $tag is not $commit"
git -C "$work/cpp-client" checkout -q --detach FETCH_HEAD

section "Waiting for $commit on github.com/$GITHUB_REPO"
# Customers download the release from GitHub, so the port is pinned to the GitHub archive of the commit.
archive_url="https://github.com/${GITHUB_REPO}/archive/${commit}.tar.gz"
deadline=$(( $(date +%s) + GITHUB_WAIT_MINUTES * 60 ))
until curl -fsSL --retry 3 -o "$work/source.tar.gz" "$archive_url"; do
    (( $(date +%s) < deadline )) || fail "$commit is not on github.com/$GITHUB_REPO after ${GITHUB_WAIT_MINUTES} minutes; sync cpp-client to GitHub (reposync) and run again"
    echo "not there yet, retrying in 60s"
    sleep 60
done
sha512="$(sha512sum "$work/source.tar.gz" | cut -d' ' -f1)"
echo "archive SHA512: $sha512"

section "Generating ports"
python3 -I "$registry_dir/tools/update_ports.py" --source "$work/cpp-client" --registry "$registry_dir" \
    --commit "$commit" --sha512 "$sha512" --github-repo "$GITHUB_REPO" --port-version "$PORT_VERSION" \
    --summary "$work/summary.json" "${release_tags[@]}"
mapfile -t changed < <(python3 -I -c 'import json,sys; [print(c["port"]) for c in json.load(open(sys.argv[1]))["changes"]]' "$work/summary.json")
if (( ${#changed[@]} == 0 )); then
    echo "The registry already has this release; nothing to do."
    if [[ "$DRY_RUN" == true ]]; then
        # Still worth a test: the registry as it is (for example a branch with a hand-maintained port change).
        section "Dry run: installing the registry at $(git -C "$registry_dir" rev-parse --short HEAD) into consumer projects"
        "$registry_dir/tools/test-install.sh" "$registry_dir" "$(git -C "$registry_dir" rev-parse HEAD)" \
            "$work/cpp-client" "$work/consumers"
    fi
    exit 0
fi
title="$(python3 -I -c '
import json, sys
changes = json.load(open(sys.argv[1]))["changes"]
print("release: " + ", ".join(c["port"] + " " + c["version"] + ("#%d" % c["port_version"] if c["port_version"] else "") for c in changes))
' "$work/summary.json")"
branch="release/cpp-client-${commit:0:12}-pv${PORT_VERSION}"
echo "$title"

if [[ "$DRY_RUN" == false ]] && [[ -n "$(git_hc ls-remote --heads "$REGISTRY_URL" "refs/heads/${branch}")" ]]; then
    echo "Branch $branch already exists: another run (or an earlier one) prepared this release. Nothing to do."
    exit 0
fi

section "Adding versions"
cd "$registry_dir"
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-split-vcpkg-registry release}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-noreply@harness.io}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
git checkout -q -B "$branch"
for port in "${changed[@]}"; do "$vcpkg" format-manifest "ports/${port}/vcpkg.json"; done
git add ports
# x-add-version records the git tree of each port, so the ports are committed first and the versions amended in.
git commit -q -m "$title" -m "Generated from cpp-client ${commit} (${release_tags[*]}) by tools/release.sh."
"$vcpkg" x-add-version --all --x-builtin-ports-root=ports --x-builtin-registry-versions-dir=versions
git add versions
git commit -q --amend --no-edit
git show --stat --format='%H %s' HEAD

section "Installing from the registry into consumer projects"
"$registry_dir/tools/test-install.sh" "$registry_dir" "$(git rev-parse HEAD)" "$work/cpp-client" "$work/consumers"

if [[ "$DRY_RUN" == true ]]; then
    section "Dry run: nothing pushed"
    git --no-pager show --stat HEAD
    exit 0
fi

section "Pushing $branch"
if ! git_hc push -q "$REGISTRY_URL" "HEAD:refs/heads/${branch}"; then
    [[ -n "$(git_hc ls-remote --heads "$REGISTRY_URL" "refs/heads/${branch}")" ]] || fail "push of $branch failed"
    echo "Another run pushed $branch first. Nothing to do."
    exit 0
fi

section "Opening the pull request"
python3 -I - "$title" "$branch" "$commit" "$work/summary.json" >"$work/pr.json" <<'EOF'
import json, sys
title, branch, commit, summary = sys.argv[1:5]
changes = json.load(open(summary))["changes"]
lines = [f"Generated by the split_vcpkg_registry_release_cpp_client pipeline from cpp-client `{commit}`.", ""]
lines += [f"- `{c['port']}` {c['version']}" + (f" (port-version {c['port_version']})" if c["port_version"] else "") + f" from `{c['tag']}`" for c in changes]
lines += ["", "The pipeline installed the client-side, the server-side and both products from this branch and built a consumer for each.",
          "Merging publishes the ports: customers pick them up once the registry is synced to GitHub and they move their baseline."]
print(json.dumps({"title": title, "description": "\n".join(lines), "source_branch": branch, "target_branch": "main"}))
EOF
status="$(curl -sS -o "$work/pr-response.json" -w '%{http_code}' -X POST \
    "${CODE_API}/pullreq?accountIdentifier=${ACCOUNT}&orgIdentifier=${ORG}&projectIdentifier=${PROJECT}" \
    -H "x-api-key: ${HC_TOKEN}" -H 'Content-Type: application/json' --data-binary "@$work/pr.json")"
case "$status" in
    200|201) python3 -I -c 'import json,sys; print("Opened pull request #%s" % json.load(open(sys.argv[1])).get("number"))' "$work/pr-response.json" ;;
    409) echo "A pull request for $branch already exists." ;;
    *) cat "$work/pr-response.json" >&2; fail "creating the pull request returned HTTP $status (the branch $branch is pushed; open it by hand)" ;;
esac
