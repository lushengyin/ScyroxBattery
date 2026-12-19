#!/bin/bash
set -euo pipefail

# Cut a versioned release of ScyroxBattery:
#   tests -> (bump VERSION + Info.plist) -> build -> DMG + SHA256 -> commit ->
#   tag v<version> -> push branch/tag -> GitHub Release with DMG attached.
#
# Usage:
#   ./scripts/release.sh <version> [options]
#   ./scripts/release.sh --bump <patch|minor|major> [options]
#
# Options:
#   --notes <text>        Release notes (Markdown). Defaults to generated notes.
#   --notes-file <path>   Read release notes from a file.
#   --asset <path>        Extra asset to upload to the release (repeatable).
#   --branch <name>       Branch/ref to push to origin (default: $RELEASE_BRANCH or main).
#   -h, --help            Show this help.
#
# Examples:
#   ./scripts/release.sh 1.1.0
#   ./scripts/release.sh --bump patch --notes "修复 ..."
#   ./scripts/release.sh 1.2.0 --notes-file RELEASE_NOTES.md --asset dist/src.zip
#
# Requires a clean git tree, an `origin` remote, and an authenticated `gh` CLI.
# Refuses to continue if the version is lower than VERSION, or if tag/release
# v<version> already exists.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

usage() {
    sed -n '4,26p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
    echo "error: $*" >&2
    exit 1
}

VERSION_ARG=""
BUMP=""
NOTES_TEXT=""
NOTES_FILE=""
BRANCH="${RELEASE_BRANCH:-main}"
EXTRA_ASSETS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --bump)
            [[ $# -ge 2 ]] || die "--bump requires patch|minor|major"
            BUMP="$2"
            shift 2
            ;;
        --notes)
            [[ $# -ge 2 ]] || die "--notes requires a value"
            NOTES_TEXT="$2"
            shift 2
            ;;
        --notes-file)
            [[ $# -ge 2 ]] || die "--notes-file requires a path"
            NOTES_FILE="$2"
            shift 2
            ;;
        --asset)
            [[ $# -ge 2 ]] || die "--asset requires a path"
            EXTRA_ASSETS+=("$2")
            shift 2
            ;;
        --branch)
            [[ $# -ge 2 ]] || die "--branch requires a name"
            BRANCH="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            die "unknown option: $1 (try --help)"
            ;;
        *)
            if [[ -n "$VERSION_ARG" ]]; then
                die "unexpected argument: $1"
            fi
            VERSION_ARG="$1"
            shift
            ;;
    esac
done

if [[ -n "$VERSION_ARG" && -n "$BUMP" ]]; then
    die "pass either a version or --bump, not both"
fi
if [[ -z "$VERSION_ARG" && -z "$BUMP" ]]; then
    usage >&2
    exit 2
fi
if [[ -n "$NOTES_TEXT" && -n "$NOTES_FILE" ]]; then
    die "pass either --notes or --notes-file, not both"
fi

command -v git >/dev/null 2>&1 || die "git not found"
command -v gh >/dev/null 2>&1 || die "gh CLI not found (https://cli.github.com/)"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git repository"
git remote get-url origin >/dev/null 2>&1 || die "git remote 'origin' is not configured"
gh auth status >/dev/null 2>&1 || die "gh is not authenticated; run 'gh auth login' first"

if [[ ! -f VERSION ]]; then
    die "VERSION file not found"
fi
CURRENT_VERSION="$(tr -d '[:space:]' < VERSION)"
if [[ ! "$CURRENT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    die "current VERSION '$CURRENT_VERSION' is not MAJOR.MINOR.PATCH"
fi

if [[ -n "$BUMP" ]]; then
    IFS=. read -r cur_major cur_minor cur_patch <<< "$CURRENT_VERSION"
    case "$BUMP" in
        patch) cur_patch=$((10#$cur_patch + 1)) ;;
        minor) cur_minor=$((10#$cur_minor + 1)); cur_patch=0 ;;
        major) cur_major=$((10#$cur_major + 1)); cur_minor=0; cur_patch=0 ;;
        *) die "--bump must be patch, minor, or major (got '$BUMP')" ;;
    esac
    VERSION="$cur_major.$cur_minor.$cur_patch"
else
    VERSION="$VERSION_ARG"
fi

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    die "version must look like MAJOR.MINOR.PATCH (got '$VERSION')"
fi

IFS=. read -r cur_major cur_minor cur_patch <<< "$CURRENT_VERSION"
IFS=. read -r new_major new_minor new_patch <<< "$VERSION"
cur_num=$((10#$cur_major * 1000000 + 10#$cur_minor * 1000 + 10#$cur_patch))
new_num=$((10#$new_major * 1000000 + 10#$new_minor * 1000 + 10#$new_patch))
if (( new_num < cur_num )); then
    die "version $VERSION is lower than current VERSION $CURRENT_VERSION"
fi

if [[ -n "$NOTES_FILE" && ! -f "$NOTES_FILE" ]]; then
    die "notes file not found: $NOTES_FILE"
fi
if [[ ${#EXTRA_ASSETS[@]} -gt 0 ]]; then
    for asset in "${EXTRA_ASSETS[@]}"; do
        [[ -f "$asset" ]] || die "extra asset not found: $asset"
    done
fi

echo "==> Preflight checks (current $CURRENT_VERSION -> target $VERSION)"
if [[ -n "$(git status --porcelain)" ]]; then
    echo "error: working tree is not clean; commit or stash your changes first:" >&2
    git status --short >&2
    exit 1
fi

TAG="v$VERSION"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
    die "git tag $TAG already exists locally"
fi
git ls-remote --heads origin >/dev/null 2>&1 || die "cannot reach origin; check network and remote URL"
if [[ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ]]; then
    die "git tag $TAG already exists on origin"
fi
REPO_SLUG="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
if [[ -z "$REPO_SLUG" ]]; then
    die "could not resolve GitHub repository for origin; is the repo created and pushed?"
fi
if gh release view "$TAG" --repo "$REPO_SLUG" >/dev/null 2>&1; then
    die "GitHub release $TAG already exists in $REPO_SLUG"
fi

echo "==> Running tests"
./test.sh

if (( new_num > cur_num )); then
    echo "==> Updating VERSION to $VERSION"
    printf '%s\n' "$VERSION" > VERSION
fi

echo "==> Building DMG"
./scripts/make-dmg.sh

# Sanity-check that building only touched the version files.
DIRTY="$(git status --porcelain)"
if (( new_num > cur_num )); then
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        changed="${line:3}"
        case "$changed" in
            VERSION|Resources/Info.plist) ;;
            *) die "unexpected file changed during build: $changed" ;;
        esac
    done <<< "$DIRTY"
else
    if [[ -n "$DIRTY" ]]; then
        echo "error: unexpected changes appeared during build:" >&2
        git status --short >&2
        exit 1
    fi
fi

DMG_NAME="ScyroxBattery-$VERSION.dmg"
DMG_PATH="dist/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"
[[ -f "$DMG_PATH" ]] || die "DMG not found: $DMG_PATH"
[[ -f "$SHA_PATH" ]] || die "checksum not found: $SHA_PATH"
SHA256="$(awk '{print $1}' "$SHA_PATH")"
DMG_SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"

if (( new_num > cur_num )); then
    echo "==> Committing version bump"
    git add VERSION Resources/Info.plist
    git commit -m "Release $TAG"
fi

echo "==> Pushing branch to origin/$BRANCH"
if ! git push origin "HEAD:$BRANCH"; then
    die "failed to push HEAD to origin/$BRANCH; fix the issue and re-run (no tag was created)"
fi

echo "==> Creating and pushing tag $TAG"
git tag -a "$TAG" -m "ScyroxBattery $VERSION"
if ! git push origin "refs/tags/$TAG"; then
    git tag -d "$TAG" >/dev/null
    die "failed to push tag $TAG; removed local tag so you can re-run"
fi

if [[ -n "$NOTES_FILE" ]]; then
    RELEASE_NOTES="$(cat "$NOTES_FILE")"
elif [[ -n "$NOTES_TEXT" ]]; then
    RELEASE_NOTES="$NOTES_TEXT"
else
    RELEASE_NOTES="$(cat <<EOF
## ScyroxBattery $TAG

下载 \`$DMG_NAME\`（也可从 Releases 页面直接下载），打开 DMG 后把 \`ScyroxBattery.app\` 拖入 \`Applications\` 即可安装。

- 系统要求：macOS 13+
- 安装包：\`$DMG_NAME\`（$DMG_SIZE）
- SHA256：\`$SHA256\`

校验安装包：\`shasum -a 256 -c $DMG_NAME.sha256\`

完整功能说明、状态截图与已知限制见 [README](https://github.com/$REPO_SLUG#readme)。
EOF
)"
fi

ASSETS=("$DMG_PATH" "$SHA_PATH")
if [[ ${#EXTRA_ASSETS[@]} -gt 0 ]]; then
    for asset in "${EXTRA_ASSETS[@]}"; do
        ASSETS+=("$asset")
    done
fi

echo "==> Creating GitHub Release $TAG in $REPO_SLUG"
if ! gh release create "$TAG" "${ASSETS[@]}" \
    --repo "$REPO_SLUG" \
    --title "ScyroxBattery $TAG" \
    --notes "$RELEASE_NOTES" \
    --verify-tag; then
    echo "error: branch and tag $TAG were pushed, but creating the GitHub Release failed." >&2
    echo "Find and fix the cause, then finish manually with:" >&2
    printf '  gh release create %q' "$TAG" >&2
    for asset in "${ASSETS[@]}"; do
        printf ' %q' "$asset" >&2
    done
    printf ' --repo %q --title %q --notes-file <file> --verify-tag\n' "$REPO_SLUG" "ScyroxBattery $TAG" >&2
    exit 1
fi

RELEASE_URL="$(gh release view "$TAG" --repo "$REPO_SLUG" --json url -q .url 2>/dev/null || true)"
echo "==> Released $TAG"
echo "==> DMG: $DMG_PATH ($DMG_SIZE)"
echo "==> SHA256: $SHA256"
if [[ -n "$RELEASE_URL" ]]; then
    echo "==> Release URL: $RELEASE_URL"
fi
