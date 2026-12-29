#!/bin/bash
# Prepare and publish a KipDeck release.
#
# Usage:
#   ./scripts/release.sh prepare <major|minor|patch>
#   ./scripts/release.sh publish
#   ./scripts/release.sh current
set -euo pipefail

cd "$(dirname "$0")/.."

usage() {
  cat <<'EOF'
Usage:
  ./scripts/release.sh prepare <major|minor|patch>   Bump version and add a CHANGELOG.md skeleton
  ./scripts/release.sh publish                       Commit, tag, and push the prepared release
  ./scripts/release.sh current                       Print the current project version
EOF
}

current_version() {
  sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*//p' project.yml | head -1 | tr -d '"'
}

current_build_number() {
  sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*//p' project.yml | head -1 | tr -d '"'
}

bump_version() {
  local version="$1"
  local kind="$2"
  local major minor patch
  IFS='.' read -r major minor patch <<< "$version"

  case "$kind" in
    major)
      major=$((major + 1))
      minor=0
      patch=0
      ;;
    minor)
      minor=$((minor + 1))
      patch=0
      ;;
    patch)
      patch=$((patch + 1))
      ;;
    *)
      usage >&2
      exit 1
      ;;
  esac

  printf '%s.%s.%s\n' "$major" "$minor" "$patch"
}

ensure_git_repo() {
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Error: not inside a Git repository." >&2
    exit 1
  fi
}

changelog_section() {
  local version="$1"
  awk -v ver="$version" '
    $0 ~ "^## \\[" ver "\\]" { found=1; next }
    found && /^## \[/ { exit }
    found { print }
  ' CHANGELOG.md
}

validate_changelog() {
  local version="$1"
  if [ ! -f CHANGELOG.md ]; then
    echo "Error: CHANGELOG.md is missing." >&2
    exit 1
  fi
  if ! grep -q "^## \[${version}\]" CHANGELOG.md; then
    echo "Error: CHANGELOG.md has no section for ${version}." >&2
    exit 1
  fi

  local section
  section="$(changelog_section "$version")"
  if printf '%s\n' "$section" | grep -q "TODO"; then
    echo "Error: CHANGELOG.md for ${version} still contains TODO placeholders." >&2
    exit 1
  fi
  if ! printf '%s\n' "$section" | grep -q '^- '; then
    echo "Error: CHANGELOG.md for ${version} has no release notes." >&2
    exit 1
  fi
}

prepare_release() {
  ensure_git_repo

  local kind="${1:-}"
  local old_version new_version build_number date entry_file tmp_file
  old_version="$(current_version)"
  new_version="$(bump_version "$old_version" "$kind")"
  build_number="$(current_build_number)"
  build_number=$((build_number + 1))
  date="$(date +%Y-%m-%d)"

  if git rev-parse -q --verify "refs/tags/v${new_version}" >/dev/null; then
    echo "Error: tag v${new_version} already exists." >&2
    exit 1
  fi

  sed -i '' -E "s/^([[:space:]]*MARKETING_VERSION:[[:space:]]*).*/\\1\"${new_version}\"/" project.yml
  sed -i '' -E "s/^([[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*).*/\\1\"${build_number}\"/" project.yml

  if [ ! -f CHANGELOG.md ]; then
    cat > CHANGELOG.md <<'EOF'
# Changelog

All notable changes to KipDeck are documented in this file.

This project follows [Semantic Versioning](https://semver.org/) and the format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
EOF
  fi

  entry_file="$(mktemp)"
  cat > "$entry_file" <<EOF
## [${new_version}] - ${date}

### Added

- TODO

### Changed

- TODO

### Fixed

- TODO
EOF

  tmp_file="$(mktemp)"
  awk -v entry_file="$entry_file" '
    BEGIN {
      while ((getline line < entry_file) > 0) {
        entry = entry line "\n"
      }
      close(entry_file)
    }
    !inserted && /^## \[/ {
      printf "%s", entry
      print ""
      inserted = 1
    }
    { print }
    END {
      if (!inserted) {
        print ""
        printf "%s", entry
      }
    }
  ' CHANGELOG.md > "$tmp_file"
  mv "$tmp_file" CHANGELOG.md
  rm -f "$entry_file"

  echo "Prepared release v${new_version} (build ${build_number})."
  echo "Next: edit CHANGELOG.md for [${new_version}], then run ./scripts/release.sh publish"
}

publish_release() {
  ensure_git_repo

  local version branch remote tag
  version="$(current_version)"
  tag="v${version}"
  remote="${KIPDECK_GIT_REMOTE:-origin}"

  if ! git remote get-url "$remote" >/dev/null 2>&1; then
    echo "Error: Git remote '${remote}' is not configured." >&2
    echo "Add a remote first, for example:" >&2
    echo "  git remote add origin https://github.com/kipbase/KipDeck.git" >&2
    exit 1
  fi

  validate_changelog "$version"

  if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null; then
    echo "Error: tag ${tag} already exists." >&2
    exit 1
  fi

  branch="$(git symbolic-ref --short HEAD)"
  if [ -z "$branch" ]; then
    echo "Error: detached HEAD; switch to a branch before publishing." >&2
    exit 1
  fi

  git add -A
  if git diff --cached --quiet; then
    echo "Error: nothing to commit." >&2
    exit 1
  fi
  git commit -m "Release ${tag}"
  git tag -a "$tag" -m "KipDeck ${version}"

  git push "$remote" "$branch"
  git push "$remote" "$tag"

  echo "Pushed ${branch} and tag ${tag}. GitHub Actions will build and publish the release."
}

command="${1:-}"
case "$command" in
  prepare)
    prepare_release "${2:-}"
    ;;
  publish)
    publish_release
    ;;
  current)
    current_version
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac