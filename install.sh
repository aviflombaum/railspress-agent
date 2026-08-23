#!/bin/sh

set -eu

PRODUCT="railspress-agent"
REPOSITORY="aviflombaum/railspress-agent"
GITHUB_ORIGIN="https://github.com"
ARCHIVE_NAME="railspress-agent.tar.gz"
CHECKSUMS_NAME="SHA256SUMS"
MINIMUM_RUBY="3.3.0"
MINIMUM_CURL="8.4.0"
MAX_REDIRECTS="4"
MAX_ARCHIVE_BYTES="67108864"
MAX_CHECKSUM_BYTES="1024"

usage() {
  printf '%s\n' \
    'Usage: install.sh [--version VERSION] [--codex|--claude|--all|--no-adapters]' \
    '                  [--interactive|--non-interactive]' \
    '                  [--fix-permissions] [--add-to-path]' \
    '                  [--profile FILE] [--dry-run] [--help]' \
    '' \
    'Installs the latest stable RailsPress Agent release unless --version is given.' \
    'Set RAILSPRESS_RELEASE_DIR to an absolute local directory containing' \
    'railspress-agent.tar.gz and SHA256SUMS; this requires --version.' \
    'Setup is interactive when a controlling terminal is available outside CI.' \
    'Explicit interaction flags override automatic terminal detection.'
}

fail() {
  printf '%s\n' "railspress-agent installer: $*" >&2
  exit 1
}

VERSION=""
ADAPTERS=""
ADAPTERS_EXPLICIT=0
DRY_RUN=0
INTERACTIVE=0
INTERACTION_EXPLICIT=0
FIX_PERMISSIONS=0
ADD_TO_PATH=0
PROFILE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      [ "$#" -ge 2 ] || fail "--version requires a value"
      [ -z "$VERSION" ] || fail "--version may be specified only once"
      VERSION=$2
      shift 2
      ;;
    --codex|--claude|--all|--no-adapters)
      [ "$ADAPTERS_EXPLICIT" -eq 0 ] || fail "choose only one adapter selector"
      if [ "$1" = "--no-adapters" ]; then ADAPTERS=none; else ADAPTERS=${1#--}; fi
      ADAPTERS_EXPLICIT=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --interactive)
      [ "$INTERACTION_EXPLICIT" -eq 0 ] || fail "choose only one interaction mode"
      INTERACTIVE=1
      INTERACTION_EXPLICIT=1
      shift
      ;;
    --non-interactive)
      [ "$INTERACTION_EXPLICIT" -eq 0 ] || fail "choose only one interaction mode"
      INTERACTIVE=0
      INTERACTION_EXPLICIT=1
      shift
      ;;
    --fix-permissions)
      FIX_PERMISSIONS=1
      shift
      ;;
    --add-to-path)
      ADD_TO_PATH=1
      shift
      ;;
    --profile)
      [ "$#" -ge 2 ] || fail "--profile requires a value"
      [ -z "$PROFILE" ] || fail "--profile may be specified only once"
      PROFILE=$2
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    --)
      shift
      [ "$#" -eq 0 ] || fail "unexpected positional arguments"
      ;;
    *)
      fail "unknown option: $1"
      ;;
  esac
done

[ "$(id -u 2>/dev/null || printf 'unknown')" != "0" ] ||
  fail "refusing to install as root; run as your normal user without sudo"
[ -z "${SUDO_USER-}${SUDO_UID-}${SUDO_GID-}" ] ||
  fail "refusing an ambiguous sudo environment; start a fresh non-sudo shell"

[ -n "${HOME-}" ] || fail "HOME is not set"
case "$HOME" in
  /*) ;;
  *) fail "HOME must be an absolute path" ;;
esac
[ -d "$HOME" ] || fail "HOME must name an existing directory: $HOME"
[ ! -L "$HOME" ] || fail "HOME must not be a symlink: $HOME"
[ -n "${PATH-}" ] || fail "PATH is not set"

SYSTEM=$(uname -s 2>/dev/null || printf 'unknown')
ARCHITECTURE=$(uname -m 2>/dev/null || printf 'unknown')
case "$SYSTEM" in
  Darwin|Linux) ;;
  *) fail "unsupported operating system: $SYSTEM (supported: macOS and Linux)" ;;
esac
case "$ARCHITECTURE" in
  x86_64|amd64|arm64|aarch64) ;;
  *) fail "unsupported architecture: $ARCHITECTURE" ;;
esac

CURL=""
TAR=$(command -v tar 2>/dev/null || true)
RUBY=$(command -v ruby 2>/dev/null || true)
ENV_COMMAND=$(command -v env 2>/dev/null || true)
[ -n "$TAR" ] || fail "tar is required"
[ -n "$RUBY" ] || fail "Ruby $MINIMUM_RUBY or newer is required"
[ -n "$ENV_COMMAND" ] || fail "env is required"

ruby_clean() {
  "$ENV_COMMAND" -i HOME="$HOME" PATH="$PATH" LC_ALL=C LANG=C "$RUBY" "$@"
}

if ! ruby_clean -e '
  parts = ->(value) { values = value.split(".").first(3).map(&:to_i); values.fill(0, values.length...3) }
  exit((parts.call(RUBY_VERSION) <=> parts.call(ARGV[0])).negative? ? 1 : 0)
' "$MINIMUM_RUBY"; then
  fail "Ruby $MINIMUM_RUBY or newer is required (found $(ruby_clean -e 'print RUBY_VERSION'))"
fi

if [ "$INTERACTION_EXPLICIT" -eq 0 ]; then
  case "${CI-}" in
    ""|0|false|FALSE|no|NO|off|OFF)
      if ruby_clean -e '
        begin
          terminal = File.open("/dev/tty", "r+")
          exit(terminal.tty? ? 0 : 1)
        rescue SystemCallError
          exit 1
        ensure
          terminal&.close
        end
      '; then
        INTERACTIVE=1
      fi
      ;;
  esac
fi

if ! ruby_clean -rdigest -rfileutils -ripaddr -rjson -rnet/http -ropenssl \
    -roptparse -rpathname -rsecurerandom -rshellwords -rstringio -rtempfile \
    -rtmpdir -ruri -ryaml -rzlib -e '
  home = ARGV.fetch(0)
  abort "HOME contains control characters" if home.match?(/[\x00-\x1f\x7f]/)
  stat = File.lstat(home)
  abort "HOME must not be a symlink" if stat.symlink?
  abort "HOME is not owned by the current user" unless stat.directory? && stat.uid == Process.uid
' "$HOME"; then
  fail "Ruby standard-library or HOME ownership preflight failed"
fi

RELEASE_DIR=${RAILSPRESS_RELEASE_DIR-}
if [ -n "$RELEASE_DIR" ]; then
  [ -n "$VERSION" ] || fail "RAILSPRESS_RELEASE_DIR requires --version"
  case "$RELEASE_DIR" in
    /*) ;;
    *) fail "RAILSPRESS_RELEASE_DIR must be an absolute path" ;;
  esac
  if ! ruby_clean -e '
    path = ARGV.fetch(0)
    abort "RAILSPRESS_RELEASE_DIR contains control characters" if path.match?(/[\x00-\x1f\x7f]/)
    stat = File.lstat(path)
    abort "RAILSPRESS_RELEASE_DIR must not be a symlink" if stat.symlink?
    abort "RAILSPRESS_RELEASE_DIR must be a current-user-owned directory" unless stat.directory? && stat.uid == Process.uid
    abort "RAILSPRESS_RELEASE_DIR must not be group- or world-writable" unless (stat.mode & 0o022).zero?
  ' "$RELEASE_DIR"; then
    fail "local release directory safety validation failed"
  fi
else
  CURL=$(command -v curl 2>/dev/null || true)
  [ -n "$CURL" ] || fail "curl is required unless RAILSPRESS_RELEASE_DIR is set"
  CURL_VERSION=$(
    "$CURL" -q --version 2>/dev/null |
      sed -n '1{s/^curl \([0-9][0-9.]*\).*/\1/p;q;}'
  )
  [ -n "$CURL_VERSION" ] || fail "cannot determine curl version"
  if ! ruby_clean -e '
    parts = ->(value) { values = value.split(".").first(3).map(&:to_i); values.fill(0, values.length...3) }
    exit((parts.call(ARGV[0]) <=> parts.call(ARGV[1])).negative? ? 1 : 0)
  ' "$CURL_VERSION" "$MINIMUM_CURL"; then
    fail "curl $MINIMUM_CURL or newer is required for bounded TLS downloads"
  fi
fi

validate_version() {
  version_value=$1
  version_kind=$2
  ruby_clean -e '
    pattern = /\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z/
    exit 1 if ARGV.fetch(0).bytesize > 128
    match = pattern.match(ARGV.fetch(0))
    exit 1 unless match
    exit 1 if ARGV.fetch(1) == "stable" && match[4]
  ' "$version_value" "$version_kind"
}

curl_base() {
  "$CURL" -q \
    --proto '=https' \
    --proto-redir '=https' \
    --tlsv1.2 \
    --fail \
    --silent \
    --show-error \
    --location \
    --max-redirs "$MAX_REDIRECTS" \
    --connect-timeout 10 \
    --max-time 120 \
    --retry 2 \
    --retry-delay 1 \
    "$@"
}

validate_asset_effective_url() {
  case "$1" in
    https://github.com/*|https://release-assets.githubusercontent.com/*|https://objects.githubusercontent.com/*) ;;
    *) fail "asset download escaped the approved HTTPS GitHub hosts: $1" ;;
  esac
}

if [ -n "$VERSION" ]; then
  validate_version "$VERSION" exact || fail "invalid semantic version: $VERSION"
else
  LATEST_URL="$GITHUB_ORIGIN/$REPOSITORY/releases/latest"
  EFFECTIVE_LATEST=$(curl_base --head --output /dev/null --write-out '%{url_effective}' "$LATEST_URL") ||
    fail "could not resolve the latest stable GitHub release"
  case "$EFFECTIVE_LATEST" in
    "$GITHUB_ORIGIN/$REPOSITORY/releases/tag/v"*)
      VERSION=${EFFECTIVE_LATEST#"$GITHUB_ORIGIN/$REPOSITORY/releases/tag/v"}
      ;;
    *)
      fail "latest release resolved to an unexpected URL: $EFFECTIVE_LATEST"
      ;;
  esac
  validate_version "$VERSION" stable ||
    fail "latest release did not resolve to a stable semantic version: $VERSION"
  [ "$EFFECTIVE_LATEST" = "$GITHUB_ORIGIN/$REPOSITORY/releases/tag/v$VERSION" ] ||
    fail "latest release URL contained unexpected path, query, or fragment data"
fi

if [ "$ADAPTERS_EXPLICIT" -eq 0 ]; then
  CODEX_DETECTED=0
  CLAUDE_DETECTED=0
  if { [ -n "${CODEX_HOME-}" ] || [ -d "$HOME/.codex" ]; }; then CODEX_DETECTED=1; fi
  if { [ -n "${CLAUDE_HOME-}" ] || [ -d "$HOME/.claude" ]; }; then CLAUDE_DETECTED=1; fi
  if [ "$CODEX_DETECTED" -eq 1 ] && [ "$CLAUDE_DETECTED" -eq 1 ]; then
    ADAPTERS=all
  elif [ "$CODEX_DETECTED" -eq 1 ]; then
    ADAPTERS=codex
  elif [ "$CLAUDE_DETECTED" -eq 1 ]; then
    ADAPTERS=claude
  else
    ADAPTERS=none
  fi
fi

if [ -n "${CODEX_HOME-}" ]; then
  case "$CODEX_HOME" in /*) ;; *) fail "CODEX_HOME must be an absolute path" ;; esac
fi
if [ -n "${CLAUDE_HOME-}" ]; then
  case "$CLAUDE_HOME" in /*) ;; *) fail "CLAUDE_HOME must be an absolute path" ;; esac
fi

umask 077
TEMP_BASE=${TMPDIR:-/tmp}
case "$TEMP_BASE" in
  /*) ;;
  *) fail "TMPDIR must be an absolute path" ;;
esac
TEMP_DIR=$(mktemp -d "$TEMP_BASE/railspress-agent.XXXXXXXX") ||
  fail "could not create a private temporary directory"
cleanup() {
  if [ -n "${TEMP_DIR-}" ] && [ -d "$TEMP_DIR" ]; then
    rm -rf "$TEMP_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

ARCHIVE="$TEMP_DIR/$ARCHIVE_NAME"
CHECKSUMS="$TEMP_DIR/$CHECKSUMS_NAME"
RELEASE_BASE="$GITHUB_ORIGIN/$REPOSITORY/releases/download/v$VERSION"

download_file() {
  download_url=$1
  download_destination=$2
  download_label=$3
  download_limit=$4
  effective_url=$(curl_base --max-filesize "$download_limit" --output "$download_destination" --write-out '%{url_effective}' "$download_url") ||
    fail "failed to download $download_label for RailsPress Agent $VERSION"
  validate_asset_effective_url "$effective_url"
  [ -f "$download_destination" ] || fail "$download_label download did not produce a regular file"
}

if [ -n "$RELEASE_DIR" ]; then
  if ! ruby_clean -e '
    source_dir, archive_name, checksums_name, archive_destination, checksums_destination = ARGV
    [[archive_name, archive_destination], [checksums_name, checksums_destination]].each do |name, destination|
      source = File.join(source_dir, name)
      File.open(source, File::RDONLY | File::NOFOLLOW) do |input|
        stat = input.stat
        abort "local release asset must be a regular file: #{source}" unless stat.file?
        abort "local release asset must be current-user-owned: #{source}" unless stat.uid == Process.uid
        abort "local release asset must not be group- or world-writable: #{source}" unless (stat.mode & 0o022).zero?
        File.open(destination, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |output|
          IO.copy_stream(input, output)
          output.flush
          output.fsync
        end
      end
    end
  ' "$RELEASE_DIR" "$ARCHIVE_NAME" "$CHECKSUMS_NAME" "$ARCHIVE" "$CHECKSUMS"; then
    fail "failed to copy local release assets for RailsPress Agent $VERSION"
  fi
else
  download_file "$RELEASE_BASE/$ARCHIVE_NAME" "$ARCHIVE" "release archive" "$MAX_ARCHIVE_BYTES"
  download_file "$RELEASE_BASE/$CHECKSUMS_NAME" "$CHECKSUMS" "release checksums" "$MAX_CHECKSUM_BYTES"
fi

ARCHIVE_BYTES=$(wc -c < "$ARCHIVE" | tr -d '[:space:]')
CHECKSUM_BYTES=$(wc -c < "$CHECKSUMS" | tr -d '[:space:]')
case "$ARCHIVE_BYTES" in ''|*[!0-9]*) fail "cannot determine release archive size" ;; esac
case "$CHECKSUM_BYTES" in ''|*[!0-9]*) fail "cannot determine checksum file size" ;; esac
[ "$ARCHIVE_BYTES" -le "$MAX_ARCHIVE_BYTES" ] || fail "release archive exceeds the 64 MiB download limit"
[ "$CHECKSUM_BYTES" -le "$MAX_CHECKSUM_BYTES" ] || fail "release checksum file is unexpectedly large"

EXPECTED_SHA256=$(
  ruby_clean -rdigest -e '
    archive, checksums, expected_name = ARGV
    content = File.binread(checksums)
    pattern = /\A([a-f0-9]{64})  ([A-Za-z0-9._-]+)\n\z/
    match = pattern.match(content) or abort "invalid SHA256SUMS format"
    abort "unexpected checksum filename" unless match[2] == expected_name
    actual = Digest::SHA256.file(archive).hexdigest
    abort "release archive checksum mismatch" unless actual == match[1]
    print match[1]
  ' "$ARCHIVE" "$CHECKSUMS" "$ARCHIVE_NAME"
) || fail "release archive checksum verification failed"

ARCHIVE_ROOT="$PRODUCT-$VERSION"
if ! ruby_clean -rzlib -e '
  block = 512
  archive, expected_root = ARGV
  count = 0
  total = 0
  seen = {}
  entrypoint = "#{expected_root}/bin/railspress-agent"
  manifest = "#{expected_root}/release.json"
  required = { entrypoint => false, manifest => false }
  parse_octal = lambda do |bytes, label|
    text = bytes.delete("\0 ")
    abort "invalid #{label}" unless text.match?(/\A[0-7]+\z/)
    text.to_i(8)
  end
  Zlib::GzipReader.open(archive) do |io|
    loop do
      header = io.read(block)
      abort "truncated tar header" unless header&.bytesize == block
      break if header == "\0" * block
      copy = header.dup
      stored = parse_octal.call(copy.byteslice(148, 8), "tar checksum")
      copy[148, 8] = " " * 8
      abort "tar header checksum mismatch" unless stored == copy.bytes.sum
      cstring = ->(bytes) { bytes.split("\0", 2).first }
      name = cstring.call(header.byteslice(0, 100))
      prefix = cstring.call(header.byteslice(345, 155))
      path = (prefix.empty? ? name : "#{prefix}/#{name}").dup.force_encoding(Encoding::UTF_8)
      abort "unsafe archive member name" unless path.valid_encoding? && path.bytesize.between?(1, 255)
      abort "unsafe archive member name" if path.start_with?("/") || path.include?("\\") || path.match?(/[\x00-\x1f\x7f]/)
      components = path.split("/", -1)
      abort "unsafe archive member path" if components.any? { |part| part.empty? || part == "." || part == ".." }
      abort "unexpected archive root" unless components.length >= 2 && components.first == expected_root
      abort "duplicate archive member" if seen[path]
      seen[path] = true
      count += 1
      abort "archive contains too many members" if count > 2_000
      type = header.byteslice(156, 1)
      abort "archive contains a non-regular member" unless type == "0" || type == "\0"
      mode = parse_octal.call(header.byteslice(100, 8), "member mode") & 0o777
      abort "archive member has unsafe mode" unless [0o644, 0o755].include?(mode)
      size = parse_octal.call(header.byteslice(124, 12), "member size")
      abort "archive member is too large" if size > 16 * 1024 * 1024
      total += size
      abort "archive expands beyond 64 MiB" if total > 64 * 1024 * 1024
      required[path] = true if required.key?(path)
      abort "packaged CLI is not executable" if path == entrypoint && mode != 0o755
      remaining = size + ((block - (size % block)) % block)
      while remaining > 0
        chunk = io.read([remaining, 64 * 1024].min)
        abort "truncated archive member" unless chunk && !chunk.empty?
        remaining -= chunk.bytesize
      end
    end
  end
  abort "archive is missing the packaged CLI or release manifest" unless required.values.all?
' "$ARCHIVE" "$ARCHIVE_ROOT"; then
  fail "release archive member safety validation failed"
fi

EXTRACTED="$TEMP_DIR/extracted"
mkdir -m 700 "$EXTRACTED" || fail "could not create archive staging directory"
"$ENV_COMMAND" -i PATH="$PATH" LC_ALL=C LANG=C "$TAR" -xzf "$ARCHIVE" -C "$EXTRACTED" ||
  fail "could not extract the verified release archive"
ENTRYPOINT="$EXTRACTED/$ARCHIVE_ROOT/bin/railspress-agent"
if [ ! -f "$ENTRYPOINT" ] || [ -L "$ENTRYPOINT" ]; then
  fail "verified archive did not contain the packaged CLI"
fi

set -- "$RUBY" "$ENTRYPOINT" internal-install-archive "$ARCHIVE" \
  --version "$VERSION" --sha256 "$EXPECTED_SHA256" --adapters "$ADAPTERS"
if [ "$DRY_RUN" -eq 1 ]; then
  set -- "$@" --dry-run
fi
if [ "$INTERACTIVE" -eq 1 ]; then
  set -- "$@" --interactive
else
  set -- "$@" --non-interactive
fi
if [ "$FIX_PERMISSIONS" -eq 1 ]; then
  set -- "$@" --fix-permissions
fi
if [ "$ADD_TO_PATH" -eq 1 ]; then
  set -- "$@" --add-to-path
fi
if [ -n "$PROFILE" ]; then
  set -- "$@" --profile "$PROFILE"
fi

if [ -n "${CODEX_HOME-}" ] && [ -n "${CLAUDE_HOME-}" ]; then
  "$ENV_COMMAND" -i HOME="$HOME" PATH="$PATH" LC_ALL=C LANG=C \
    SHELL="${SHELL-}" CODEX_HOME="$CODEX_HOME" CLAUDE_HOME="$CLAUDE_HOME" "$@"
elif [ -n "${CODEX_HOME-}" ]; then
  "$ENV_COMMAND" -i HOME="$HOME" PATH="$PATH" LC_ALL=C LANG=C \
    SHELL="${SHELL-}" CODEX_HOME="$CODEX_HOME" "$@"
elif [ -n "${CLAUDE_HOME-}" ]; then
  "$ENV_COMMAND" -i HOME="$HOME" PATH="$PATH" LC_ALL=C LANG=C \
    SHELL="${SHELL-}" CLAUDE_HOME="$CLAUDE_HOME" "$@"
else
  "$ENV_COMMAND" -i HOME="$HOME" PATH="$PATH" LC_ALL=C LANG=C SHELL="${SHELL-}" "$@"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  printf '%s\n' "RailsPress Agent $VERSION dry-run completed; no durable files were changed."
else
  printf '%s\n' "RailsPress Agent $VERSION installation completed."
  printf '%s\n' "Command: $HOME/.railspress/bin/railspress-agent"
  case ":$PATH:" in
    *":$HOME/.railspress/bin:"*) ;;
    *)
      if [ "$INTERACTIVE" -eq 1 ] || [ "$ADD_TO_PATH" -eq 1 ]; then
        printf '%s\n' "Restart your shell if its startup file was updated; otherwise add $HOME/.railspress/bin to PATH manually."
      else
        printf '%s\n' "Add $HOME/.railspress/bin to PATH manually if needed; no shell profile was modified."
      fi
      ;;
  esac
  printf '%s\n' "Tokens, trust bindings, and project manifests were not touched."
  if [ "$ADAPTERS" = "none" ] && [ "$ADAPTERS_EXPLICIT" -eq 0 ]; then
    printf '%s\n' "No Codex or Claude runtime was detected; install an adapter later with:"
    printf "  '%s' install codex\n" "$HOME/.railspress/bin/railspress-agent"
    printf "  '%s' install claude\n" "$HOME/.railspress/bin/railspress-agent"
  fi
fi
