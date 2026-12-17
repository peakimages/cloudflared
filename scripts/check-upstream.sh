#!/usr/bin/env bash
set -euo pipefail

OPTION="$*"
REPOSITORY=cloudflare/cloudflared
BUILD_FILES="Dockerfile,Makefile,check-fips.sh,.ci/scripts/linux/build-packages.sh,.ci/scripts/linux/build-packages-fips.sh"
VERSION_FILE=release.json
PATCH_FILE=src/patches/dependencies.patch
CHANGE_DIRECTORY=.changes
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
	compare_build_files
	write_upstream_json
	update_dockerfile
	check_dependencies
	patch_vulnerabilities
	check_unreleased
	compare_go_versions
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
	bump="none" update=""
	if [ "$version" = "$pinned" ]; then
		ok "cloudflared $BOLD$pinned$RESET is pinned and the newest release on GitHub"
		return
	fi
	info "GitHub lists cloudflared $BOLD$version$RESET, $pinned is pinned"
	update="cloudflared $version"
}

compare_build_files() {
	local file
	: > "$WORK_DIR/build.diff"
	[ "$version" != "$pinned" ] || return 0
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

write_upstream_json() {
	[ "$version" != "$pinned" ] || return 0
	jq --tab --arg version "$version" --arg repository "https://github.com/$REPOSITORY" --arg commit "$commit" \
		'.cloudflared.latest = {$version, $repository, $commit}' src/upstream.json > "$WORK_DIR/upstream.json"
	cp "$WORK_DIR/upstream.json" src/upstream.json
	ok "src/upstream.json pins $BOLD$version$RESET with commit ${commit:0:10}"
}

update_dockerfile() {
	[ "$version" != "$pinned" ] || return 0
	sed -E "s|^ARG CLOUDFLARED_VERSION=.*|ARG CLOUDFLARED_VERSION=$version|" src/Dockerfile > "$WORK_DIR/Dockerfile"
	cp "$WORK_DIR/Dockerfile" src/Dockerfile
	ok "src/Dockerfile sets CLOUDFLARED_VERSION $BOLD$version$RESET"
}

check_dependencies() {
	UPDATES_FILE="$WORK_DIR/updates.tsv" scripts/check-dependencies.sh
}

patch_vulnerabilities() {
	UPDATES_FILE="$WORK_DIR/updates.tsv" scripts/patch-dependencies.sh --patch
	[ -s "$WORK_DIR/updates.tsv" ] || [ "$version" != "$pinned" ] || exit 0
	[ -s "$WORK_DIR/updates.tsv" ] || return 0
	dependencies="$(awk -F '\t' '!seen[$2]++ { names[++count] = $2 }
		END { if (count > 3) print count " dependencies"; else for (i = 1; i <= count; i++) printf "%s%s", names[i], (i == count ? "\n" : (i == count - 1 ? " and " : ", ")) }' "$WORK_DIR/updates.tsv")"
	bump="patch"
	! grep -q '^minor' "$WORK_DIR/updates.tsv" || bump="minor"
	update="${update:+$update with }$dependencies"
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
	[ "$version" != "$pinned" ] || return 0
	ours="$(sed -nE 's/^ARG GO_IMAGE=golang:([0-9.]+)-.*/\1/p' src/Dockerfile)"
	required="$(fetch "$version" go.mod | sed -nE 's/^(go |toolchain go)([0-9.]+)$/\2/p' | sort -V | tail -n 1)"
	[ "$(printf '%s\n' "$ours" "$required" | sort -V | head -n 1)" = "$required" ] \
		|| die "cloudflared $version requires Go $required, src/Dockerfile builds with Go $ours"
	ok "src/Dockerfile builds with Go $BOLD$ours$RESET, cloudflared $version requires Go $required"
}

link_release_notes() {
	local skipped release
	[ "$version" != "$pinned" ] || return 0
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
	local upstream=""
	[ "$version" = "$pinned" ] || upstream="cloudflared from v$pinned to v$version, see $notes"
	awk -F '\t' -v upstream="$upstream" '$1 == "security" { security = security "- " $3 "\n"; next } { changed = changed "- " $3 "\n" }
		END {
			if (upstream != "") changed = "- " upstream "\n" changed
			if (security != "") printf "### Security\n\n%s", security
			if (security != "" && changed != "") print ""
			if (changed != "") printf "### Changed\n\n%s", changed
		}' "$WORK_DIR/updates.tsv" > "$WORK_DIR/notes.md"
}

update_version() {
	[ -n "$new_image_version" ] || return 0
	[ "$new_image_version" != "$image_version" ] || return 0
	jq --tab --arg version "$new_image_version" '.stable.image = $version' "$VERSION_FILE" > "$WORK_DIR/release.json"
	cp "$WORK_DIR/release.json" "$VERSION_FILE"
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
	local title branch base
	if [ "$version" != "$pinned" ]; then
		title="feat(release): bump cloudflared version to v$version" branch="feat/cloudflared-v$version"
	elif ! grep -qv '^security' "$WORK_DIR/updates.tsv"; then
		title="fix(image): patch vulnerable Go modules" branch="fix/patch-vulnerable-go-modules"
	else
		title="build(image): bump $dependencies" branch="build/update-image-dependencies"
	fi
	{
		cat "$WORK_DIR/notes.md"
		[ -z "$new_image_version" ] || printf '\nThe merge publishes v%s-v%s.\n' "$version" "$new_image_version"
		[ ! -s "$WORK_DIR/build.diff" ] || printf '\n> [!NOTE]\n> The build files of cloudflared changed, check the go build in src/Dockerfile against them:\n>\n> ~~~diff\n%s\n> ~~~\n' \
			"$(sed 's/^/> /' "$WORK_DIR/build.diff")"
		printf '\n> [!IMPORTANT]\n> Squash merge this PR to keep the commit history clean.\n'
	} > "$WORK_DIR/body.md"
	base="$(git branch --show-current)"
	[ "$base" = main ] || branch="$branch-${base//\//-}"
	if [ "$OPTION" != --pull-request ]; then
		info "--pull-request opens $title from $branch, or updates its pull request"
		return
	fi
	gh auth setup-git
	git switch --quiet --create "$branch"
	git add --all -- "$VERSION_FILE" CHANGELOG.md src/Dockerfile src/upstream.json
	# git commit --all skips a new patch, and git add fails on a path that is neither on disk nor tracked
	[ ! -e "$PATCH_FILE" ] && [ -z "$(git ls-files -- "$PATCH_FILE")" ] || git add --all -- "$PATCH_FILE"
	git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit --quiet --message "$title"
	push_pull_request
}

# Every update has one branch, the bot force pushes it onto the newest state of its base and of the dependencies until its
# pull request is merged. A pull request with a commit of someone else is left as it is, a closed one stays closed until
# the update changes
push_pull_request() {
	local tip pr=""
	if git fetch --quiet --no-tags --depth=1 origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2> /dev/null; then
		tip="$(git rev-parse "origin/$branch")"
		pr="$(gh pr list --head "$branch" --base "$base" --state open --json url --jq '.[0].url // empty')"
		if same_update "$tip"; then
			ok "$branch has $title on the newest $base already${pr:+, $pr is open}"
			return
		fi
		if [ -n "$pr" ] && [ "$(gh pr view "$pr" --json commits --jq '.commits | length')" != 1 ]; then
			info "$pr has a commit of someone else, it is left as it is"
			return
		fi
		git push --quiet --force-with-lease="refs/heads/$branch:$tip" origin "$branch"
	else
		git push --quiet --set-upstream origin "$branch"
	fi
	if [ -n "$pr" ]; then
		gh pr edit "$pr" --title "$title" --body-file "$WORK_DIR/body.md" > /dev/null
		ok "$BOLD$pr$RESET has $title on the newest $base now"
	else
		pr="$(gh pr create --base "$base" --head "$branch" --title "$title" --label bot/upstream --body-file "$WORK_DIR/body.md")"
		ok "$BOLD$pr$RESET opens $title"
	fi
	close_superseded "$pr"
}

# The update includes the changes of every other open pull request of the bot, a closed pull request can restore its branch
close_superseded() {
	local open_pr
	for open_pr in $(gh pr list --label bot/upstream --base "$base" --json url --jq '.[].url'); do
		[ "$open_pr" = "$1" ] || gh pr close "$open_pr" --delete-branch --comment "Superseded by $1"
	done
}

# The date of the CHANGELOG.md heading changes every day, the update does not
same_update() {
	git diff --quiet "$1" HEAD -- . ':(exclude)CHANGELOG.md' \
		&& [ "$(git show "$1:CHANGELOG.md" | undated)" = "$(undated < CHANGELOG.md)" ]
}

undated() { sed -E 's/^(## \[v[^]]+\]) - [0-9]{4}-[0-9]{2}-[0-9]{2}$/\1/'; }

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
