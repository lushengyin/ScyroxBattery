#!/bin/bash
set -euo pipefail

# Cut a versioned release of ScyroxBattery:
#   tests -> (bump VERSION + Info.plist) -> build -> DMG + SHA256 -> commit ->
#   tag v<version> -> push branch/tag -> GitHub Release with DMG attached.
#
# The release notes start with a 「更新内容」 section read from CHANGELOG.md
# (a `## [<version>] - YYYY-MM-DD` section is required; the run is refused
# if it is missing), followed by download/install/SHA256 info and a
# collapsible commit list.
#
# Usage:
#   ./scripts/release.sh <version> [options]
#   ./scripts/release.sh --bump <patch|minor|major> [options]
#
# Options:
#   --notes <text>        Extra release notes (Markdown) appended under 「补充说明」.
#   --notes-file <path>   Read extra release notes from a file, appended under 「补充说明」.
#   --dry-run             Print the generated release notes for the target version and exit
#                         without testing, building, tagging, or publishing
#                         (alias: --print-notes).
#   --asset <path>        Extra asset to upload to the release (repeatable).
#   --branch <name>       Branch/ref to push to origin (default: $RELEASE_BRANCH or main).
#   -h, --help            Show this help.
#
# Examples:
#   ./scripts/release.sh 1.1.0
#   ./scripts/release.sh --bump patch --notes "修复 ..."
#   ./scripts/release.sh 1.2.0 --dry-run
#   ./scripts/release.sh 1.2.0 --notes-file RELEASE_NOTES.md --asset dist/src.zip
#
# Requires a clean git tree, an `origin` remote, and an authenticated `gh` CLI.
# Refuses to continue if the version is lower than VERSION, if tag/release
# v<version> already exists, or if CHANGELOG.md has no section for the version.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

usage() {
    awk 'NR < 4 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

die() {
    echo "error: $*" >&2
    exit 1
}

CHANGELOG_FILE="CHANGELOG.md"

# Print the body of the `## [<version>]` section from CHANGELOG.md, trimmed of
# leading/trailing blank lines. Stops at the next `## ` heading or link-ref list.
changelog_section() {
    local version="$1" file="$2"
    awk -v ver="$version" '
        BEGIN {
            gsub(/\./, "\\.", ver)
            heading = "^## \\[" ver "\\]([[:space:]]|$)"
            n = 0
        }
        $0 ~ heading { in_section = 1; next }
        in_section && /^## / { exit }
        in_section && /^\[[^]]+\]:/ { exit }
        in_section {
            if (n == 0 && $0 ~ /^[[:space:]]*$/) next
            lines[++n] = $0
        }
        END {
            while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
            for (i = 1; i <= n; i++) print lines[i]
        }
    ' "$file"
}

previous_tag_for() {
    local tag="$1"
    if git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
        git describe --tags --abbrev=0 --match 'v[0-9]*' "${tag}^" 2>/dev/null || true
    else
        git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD 2>/dev/null || true
    fi
}

build_commit_details() {
    local tag="$1"
    local prev_tag ref range label commits count
    prev_tag="$(previous_tag_for "$tag")"
    if git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
        ref="$tag"
    else
        ref="HEAD"
    fi
    if [[ -n "$prev_tag" ]]; then
        range="$prev_tag..$ref"
        label="$prev_tag..$tag"
    else
        range="$ref"
        label="$tag 全部提交"
    fi
    commits="$(git log --no-decorate --format='- `%h` %s' "$range" 2>/dev/null || true)"
    [[ -n "$commits" ]] || return 0
    count="$(printf '%s\n' "$commits" | wc -l | tr -d '[:space:]')"
    printf '<details>\n<summary>提交记录（%s，%s 个提交）</summary>\n\n%s\n\n</details>\n' \
        "$label" "$count" "$commits"
}

build_release_notes() {
    local version="$1" dmg_name="$2" dmg_size="$3" sha256="$4"
    local repo_slug="$5" changelog_body="$6" extra_notes="$7"
    local tag="v$version" commit_details
    printf '## 更新内容\n\n%s\n\n---\n\n## ScyroxBattery %s\n\n' "$changelog_body" "$tag"
    printf '下载 `%s`（也可从 Releases 页面直接下载），打开 DMG 后把 `ScyroxBattery.app` 拖入 `Applications` 即可安装。\n\n' "$dmg_name"
    printf -- '- 系统要求：macOS 13+\n'
    printf -- '- 安装包：`%s`（%s）\n' "$dmg_name" "$dmg_size"
    printf -- '- SHA256：`%s`\n\n' "$sha256"
    printf '校验安装包：`shasum -a 256 -c %s.sha256`\n\n' "$dmg_name"
    printf '完整功能说明、状态截图与已知限制见 [README](https://github.com/%s#readme)。\n' "$repo_slug"
    if [[ -n "$extra_notes" ]]; then
        printf '\n## 补充说明\n\n%s\n' "$extra_notes"
    fi
    commit_details="$(build_commit_details "$tag")"
    if [[ -n "$commit_details" ]]; then
        printf '\n%s\n' "$commit_details"
    fi
}

resolve_repo_slug() {
    local slug url
    slug="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
    if [[ -z "$slug" ]]; then
        url="$(git remote get-url origin 2>/dev/null || true)"
        slug="$(printf '%s' "$url" | sed -E 's#^git@[^:]+:##; s#^https?://[^/]+/##; s#\.git$##')"
    fi
    printf '%s' "$slug"
}

VERSION_ARG=""
BUMP=""
NOTES_TEXT=""
NOTES_FILE=""
BRANCH="${RELEASE_BRANCH:-main}"
EXTRA_ASSETS=()
DRY_RUN=0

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
        --dry-run|--print-notes)
            DRY_RUN=1
            shift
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
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git repository"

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
if (( new_num < cur_num && ! DRY_RUN )); then
    die "version $VERSION is lower than current VERSION $CURRENT_VERSION"
fi

if [[ -n "$NOTES_FILE" && ! -f "$NOTES_FILE" ]]; then
    die "notes file not found: $NOTES_FILE"
fi

[[ -f "$CHANGELOG_FILE" ]] || die "CHANGELOG.md not found at repository root"
CHANGELOG_BODY="$(changelog_section "$VERSION" "$CHANGELOG_FILE")"
if [[ -z "$CHANGELOG_BODY" ]]; then
    die "CHANGELOG.md has no non-empty '## [$VERSION] - YYYY-MM-DD' section; add the update content to CHANGELOG.md before releasing $VERSION"
fi

EXTRA_NOTES=""
if [[ -n "$NOTES_FILE" ]]; then
    EXTRA_NOTES="$(cat "$NOTES_FILE")"
elif [[ -n "$NOTES_TEXT" ]]; then
    EXTRA_NOTES="$NOTES_TEXT"
fi

if (( DRY_RUN )); then
    DMG_NAME="ScyroxBattery-$VERSION.dmg"
    DMG_PATH="dist/$DMG_NAME"
    SHA_PATH="$DMG_PATH.sha256"
    if [[ -f "$DMG_PATH" ]]; then
        DMG_SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"
    else
        DMG_SIZE="构建后生成"
        echo "note: $DMG_PATH not found; using a placeholder for the DMG size" >&2
    fi
    if [[ -f "$SHA_PATH" ]]; then
        SHA256="$(awk '{print $1}' "$SHA_PATH")"
    else
        SHA256="构建后生成"
        echo "note: $SHA_PATH not found; using a placeholder for SHA256" >&2
    fi
    REPO_SLUG="$(resolve_repo_slug)"
    [[ -n "$REPO_SLUG" ]] || REPO_SLUG="<owner>/<repo>"
    build_release_notes "$VERSION" "$DMG_NAME" "$DMG_SIZE" "$SHA256" \
        "$REPO_SLUG" "$CHANGELOG_BODY" "$EXTRA_NOTES"
    exit 0
fi

command -v gh >/dev/null 2>&1 || die "gh CLI not found (https://cli.github.com/)"
git remote get-url origin >/dev/null 2>&1 || die "git remote 'origin' is not configured"
gh auth status >/dev/null 2>&1 || die "gh is not authenticated; run 'gh auth login' first"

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

RELEASE_NOTES="$(build_release_notes "$VERSION" "$DMG_NAME" "$DMG_SIZE" "$SHA256" \
    "$REPO_SLUG" "$CHANGELOG_BODY" "$EXTRA_NOTES")"
NOTES_TMP="$(mktemp)"
trap 'rm -f "$NOTES_TMP"' EXIT
printf '%s\n' "$RELEASE_NOTES" > "$NOTES_TMP"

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
    --notes-file "$NOTES_TMP" \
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
