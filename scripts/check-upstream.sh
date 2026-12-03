#!/usr/bin/env bash
set -euo pipefail

OPTION="$*"
REPOSITORY=cloudflare/cloudflared
BUILD_FILES="Makefile,check-fips.sh,.ci/scripts/linux/build-packages.sh,.ci/scripts/linux/build-packages-fips.sh"
VERSION_FILE=release.json
CHANGE_DIRECTORY=.changes
PATCH_FILE=src/patches/dependencies.patch
WORK_DIR="$(mktemp -d)"

BOLD=$'\033[1m' BLUE=$'\033[34m' GREEN=$'\033[32m' RED=$'\033[31m' RESET=$'\033[0m'

info() { printf '  %sℹ%s %s\n' "$BLUE" "$RESET" "$*"; }
ok() { printf '  %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
die() {
	printf '  %s✖%s %s\n' "$RED" "$RESET" "$*" >&2
	exit 1
}

cd "$(dirname "$0")/.."
trap 'rm -rf "$WORK_DIR"' EXIT

main() {
	[[ "$OPTION" =~ ^(--pull-request)?$ ]] || die "'$OPTION' is not an option, expected --pull-request or none"
	read_newest_release
	compare_with_pinned
	check_unreleased
	compare_go_versions
	compare_build_files
	list_dropped_dependencies
	write_upstream_json
	update_dockerfile
	update_patch
	link_release_notes
	write_notes
	update_version
	update_changelog
	open_pull_request
}

read_newest_release() {
	version="$(gh api "repos/$REPOSITORY/releases/latest" --jq .tag_name)"
	[[ "$version" =~ ^[0-9]{4}\.[0-9]+\.[0-9]+$ ]] || die "the latest release of $REPOSITORY is '$version', expected year.month.patch"
	releases="$(gh api "repos/$REPOSITORY/releases?per_page=100" --jq '.[] | select((.draft or .prerelease) | not) | .tag_name' \
		| sed -nE 's/^([0-9]+\.[0-9]+\.[0-9]+)$/\1/p')"
	commit="$(gh api "repos/$REPOSITORY/commits/refs/tags/$version" --jq .sha)"
}

compare_with_pinned() {
	pinned="$(jq -r '.cloudflared.latest.version' src/upstream.json)"
	if [ "$version" = "$pinned" ]; then
		ok "cloudflared $BOLD$pinned$RESET is pinned and the newest release on GitHub"
		exit 0
	fi
	info "GitHub lists cloudflared $BOLD$version$RESET, $pinned is pinned"
	update="cloudflared $version" bump="none"
}

check_unreleased() {
	local current count
	current="$(git branch --show-current)"
	image_version="$(jq -r .stable.image "$VERSION_FILE")"
	new_image_version=
	if [[ "$current" =~ ^(next|release/v[0-9]+\.[0-9]+)$ ]]; then
		info "$current publishes prereleases only, the next one ships $update"
	elif [ "$image_version" = 0.0.0 ]; then
		info "$VERSION_FILE sets 0.0.0, the first release ships $update"
	else
		count="$(git ls-files "$CHANGE_DIRECTORY" | grep -c '\.md$' || true)"
		[ "$count" = 0 ] || die "$count change file(s) in $CHANGE_DIRECTORY/ would ship with $update, release them first with scripts/release.sh"
		new_image_version="$(next_version "$image_version" "$bump")"
	fi
}

compare_go_versions() {
	local ours required
	ours="$(sed -nE 's/^ARG GO_IMAGE=golang:([0-9.]+)-.*/\1/p' src/Dockerfile)"
	required="$(fetch "$version" go.mod | sed -nE 's/^(go |toolchain go)([0-9.]+)$/\2/p' | sort -V | tail -n 1)"
	[ "$(printf '%s\n' "$ours" "$required" | sort -V | head -n 1)" = "$required" ] \
		|| die "cloudflared $version requires Go $required, src/Dockerfile builds with Go $ours"
	ok "src/Dockerfile builds with Go $BOLD$ours$RESET, cloudflared $version requires Go $required"
}

compare_build_files() {
	local file
	for file in ${BUILD_FILES//,/ }; do
		fetch "$pinned" "$file" > "$WORK_DIR/pinned"
		fetch "$version" "$file" > "$WORK_DIR/new"
		diff -u --label "$pinned/$file" --label "$version/$file" "$WORK_DIR/pinned" "$WORK_DIR/new" >> "$WORK_DIR/build.diff" || true
	done
	if [ ! -s "$WORK_DIR/build.diff" ]; then
		ok "the build files of cloudflared $version are the same as in $pinned"
		return
	fi
	info "the build files of cloudflared changed from $pinned to $BOLD$version$RESET, check the go build in src/Dockerfile against them"
	sed 's/^/    /' "$WORK_DIR/build.diff"
}

list_dropped_dependencies() {
	local module raised required modules=()
	dropped=
	[ -f "$PATCH_FILE" ] || return 0
	fetch "$version" go.mod > "$WORK_DIR/go.mod"
	while IFS=@ read -r module raised; do
		required="$(awk -v module="$module" '/^require \($/ { block = 1; next } /^\)/ { block = 0 } (block || sub(/^require /, "")) && $1 == module { print $2 }' "$WORK_DIR/go.mod")"
		[ -n "$required" ] && [ "$(printf '%s\n' "$required" "$raised" | sort -V | head -n 1)" != "$raised" ] || modules+=("\`$module\`")
	done < <(awk '/^diff --git/ { exit } NF == 2 { print $2 }' "$PATCH_FILE")
	[ "${#modules[@]}" -gt 0 ] || return 0
	printf -v dropped '%s, ' "${modules[@]}"
	dropped="${dropped%, }"
	[ "${#modules[@]}" -eq 1 ] || dropped="${dropped%, *} and ${dropped##*, }"
	info "the patch drops $dropped, cloudflared $version requires the fixed version"
}

write_upstream_json() {
	jq --tab --arg version "$version" --arg repository "https://github.com/$REPOSITORY" --arg commit "$commit" \
		'.cloudflared.latest = {$version, $repository, $commit}' src/upstream.json > "$WORK_DIR/upstream.json"
	cp "$WORK_DIR/upstream.json" src/upstream.json
	ok "src/upstream.json pins $BOLD$version$RESET with commit ${commit:0:10}"
}

update_dockerfile() {
	sed -E "s|^ARG CLOUDFLARED_VERSION=.*|ARG CLOUDFLARED_VERSION=$version|" src/Dockerfile > "$WORK_DIR/Dockerfile"
	cp "$WORK_DIR/Dockerfile" src/Dockerfile
	ok "src/Dockerfile sets CLOUDFLARED_VERSION $BOLD$version$RESET"
}

update_patch() {
	[ ! -f "$PATCH_FILE" ] || scripts/patch-dependencies.sh
}

link_release_notes() {
	local skipped release
	skipped="$(printf '%s\n' "$releases" "$pinned" "$version" | sort -Vu | awk -v from="$pinned" -v to="$version" '$0 == to { done = 1 } on && !done; $0 == from { on = 1 }')"
	if [ -z "$skipped" ]; then
		notes="its [release notes]($(notes_url "$version"))"
		return
	fi
	notes="the release notes of "
	for release in $skipped; do
		notes+="[v$release]($(notes_url "$release")), "
	done
	notes="${notes%, } and [v$version]($(notes_url "$version"))"
}

write_notes() {
	{
		printf -- '### Changed\n\n- cloudflared from v%s to v%s, see %s\n' "$pinned" "$version" "$notes"
		[ -z "$dropped" ] || printf '  - The patch for %s is no longer needed, as cloudflared v%s already requires the fixed versions\n' "$dropped" "$version"
	} > "$WORK_DIR/notes.md"
	{
		printf -- '## Changes\n\n- Bump cloudflared version from v%s to v%s, see %s\n' "$pinned" "$version" "$notes"
		[ -z "$dropped" ] || printf -- '- Drop %s from the dependency patch, as cloudflared v%s already requires the fixed versions\n' "$dropped" "$version"
	} > "$WORK_DIR/body.md"
}

update_version() {
	[ -n "$new_image_version" ] || return 0
	[ "$new_image_version" != "$image_version" ] || return 0
	jq --tab --arg version "$new_image_version" '.stable.image = $version' "$VERSION_FILE" > "$WORK_DIR/release.json"
	cp "$WORK_DIR/release.json" "$VERSION_FILE"
	printf -- '- Bump image version from v%s to v%s, the merge publishes it\n' "$image_version" "$new_image_version" >> "$WORK_DIR/body.md"
	ok "$VERSION_FILE sets the stable version $image_version → $BOLD$new_image_version$RESET"
}

update_changelog() {
	local tag
	[ -n "$new_image_version" ] || return 0
	tag="v$version-v$new_image_version"
	awk -v heading="## [$tag] - $(date +%Y-%m-%d)" -v notes="$WORK_DIR/notes.md" '
		/^## \[v/ && !added {
			print heading "\n"
			while ((getline line < notes) > 0) print line
			print ""
			added = 1
		}
		1
	' CHANGELOG.md > "$WORK_DIR/CHANGELOG.md"
	cp "$WORK_DIR/CHANGELOG.md" CHANGELOG.md
	ok "CHANGELOG.md lists $update under $BOLD## [$tag]$RESET"
}

open_pull_request() {
	local title="feat(release): bump cloudflared version to v$version" branch="feat/cloudflared-v$version" base new_pr open_pr
	[ ! -s "$WORK_DIR/build.diff" ] || printf '\n> [!NOTE]\n> The build files of cloudflared changed from v%s to v%s, check the go build in src/Dockerfile against them:\n>\n> ~~~diff\n%s\n> ~~~\n' \
		"$pinned" "$version" "$(sed 's/^/> /' "$WORK_DIR/build.diff")" >> "$WORK_DIR/body.md"
	base="$(git branch --show-current)"
	[ "$base" = main ] || branch="$branch-${base//\//-}"
	if [ "$OPTION" != --pull-request ]; then
		info "--pull-request opens $title from $branch"
		return
	fi
	if git ls-remote --exit-code origin "refs/heads/$branch" > /dev/null; then
		info "$branch exists on origin already, its pull request is open or the branch was kept"
		return
	fi
	printf '\n> [!IMPORTANT]\n> Squash merge this PR to keep the commit history clean.\n' >> "$WORK_DIR/body.md"
	gh auth setup-git
	git switch --quiet --create "$branch"
	git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit --all --quiet --message "$title"
	git push --quiet --set-upstream origin "$branch"
	new_pr="$(gh pr create --base "$base" --head "$branch" --title "$title" --label bot/upstream --body-file "$WORK_DIR/body.md")"
	for open_pr in $(gh pr list --label bot/upstream --base "$base" --json url --jq '.[].url'); do
		[ "$open_pr" = "$new_pr" ] || gh pr close "$open_pr" --delete-branch --comment "Superseded by $new_pr"
	done
	ok "$BOLD$new_pr$RESET opens $title"
}

next_version() {
	local major minor patch
	IFS=. read -r major minor patch <<< "$1"
	case "$2" in
		none) echo "$1" ;;
		patch) echo "$major.$minor.$((patch + 1))" ;;
		minor) echo "$major.$((minor + 1)).0" ;;
	esac
}

notes_url() { echo "https://github.com/$REPOSITORY/blob/refs/tags/$1/RELEASE_NOTES"; }

fetch() {
	curl --proto '=https' --tlsv1.2 -sSf --retry 3 "https://raw.githubusercontent.com/$REPOSITORY/refs/tags/$1/$2"
}

main
