#!/bin/sh
#
# Installs the ProtoMap CLI from its GitHub releases, or from ProtoMap's copy of them on Google Cloud when GitHub does
# not answer. The latest release:
#
#   curl -fsSL https://protomap.ai/install.sh | sh
#
# Or a version, which then stays: it turns the CLI's automatic updates off, and installing the latest release turns
# them on again:
#
#   curl -fsSL https://protomap.ai/install.sh | sh -s -- --version <version>
#
# The CLI installs to ~/.local/bin, or to PROTOMAP_INSTALL_DIR, which goes on the PATH in the profile of the user's
# shell, zsh, bash, or fish, unless it is already there. The command there is a link into ~/.protomap, where each
# version keeps a folder, versions/<version>, and bin/protomap names the current one, which `protomap update` repoints
# to update the CLI in place. A plain binary that an earlier installer put there becomes the link. Run as root, the
# script installs the CLI for every user, as a plain binary in /usr/local/bin or PROTOMAP_INSTALL_DIR, which never
# updates itself: running the script again as root upgrades it. The script says so when another CLI comes before the
# folder on the PATH, such as one installed for every user. Releases have builds for Linux and macOS on amd64 and
# arm64, named protomap-<os>-<arch>, and a SHA256SUMS file that each download must match before it replaces the
# installed CLI. Windows installs with install.ps1 instead.
#
# PROTOMAP_INSTALL_BRIEF=1 says only where the CLI went, and how it reaches the PATH, for an installer that runs this
# one as a step of its own, such as ProtoMap Self-Hosted's.
#
# PROTOMAP_RELEASES_URL replaces https://github.com/hounddogai/protomap/releases, and PROTOMAP_RELEASES_MIRROR_URL the
# copy, https://storage.googleapis.com/protomap-releases, or set empty, turns it off. Each serves the same paths, as a
# test's server does: <url>/latest/download/<file> and <url>/download/<version>/<file>.

set -eu

# Prints each argument as a line of an error, and stops.
fail() {
    printf 'Error: %s\n' "$1" >&2
    shift
    [ "$#" -eq 0 ] || printf '%s\n' "$@" >&2
    exit 1
}

say() {
    [ -n "${brief}" ] || printf '%s\n' "$@"
}

# $1 with the home folder written as ~, which reads shorter.
# The ~ is printed as is, for the reader.
# shellcheck disable=SC2088
shorten() {
    # Without a HOME, such as under `env -i` or cloud-init, no path is under it.
    if [ -n "${HOME:-}" ]; then
        case "$1" in
            "${HOME}"/*)
                printf '~/%s' "${1#"${HOME}/"}"
                return
                ;;
        esac
    fi
    printf '%s' "$1"
}

# Whether $1 is a version, which is a release's tag, such as 1.2.3 or 1.2.3-beta.1. The character check also refuses
# line breaks, which grep would read as separate lines.
is_version() {
    case "$1" in
        *[!0-9A-Za-z.-]*) return 1 ;;
    esac
    printf '%s\n' "$1" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
}

brief=''
[ "${PROTOMAP_INSTALL_BRIEF:-}" != 1 ] || brief=1
# Bold marks the title and the commands to copy, in a terminal that shows it.
bold='' reset=''
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then
    bold="$(printf '\033[1m')" reset="$(printf '\033[0m')"
fi
scripts='https://protomap.ai'
usage() {
    printf '%s\n' "Usage: curl -fsSL ${scripts}/install.sh | sh -s -- [--version <version>]" '' \
        '  -v, --version <version>  Install a specific version, such as 1.2.3 or 1.2.3-beta.1, and disable' \
        '                           automatic updates. Defaults to the latest release.' \
        '  -h, --help               Show this help message.'
}
version='' is_version_given=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        -v | --version)
            [ "$#" -ge 2 ] || fail "$1 requires a version argument, such as $1 1.2.3."
            version="$2" is_version_given=1
            shift 2
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "Unknown option: $1" 'Run with --help to see the options.' ;;
    esac
done
[ -z "${is_version_given}" ] || is_version "${version}" ||
    fail "${version} is not a valid ProtoMap CLI version." 'Expected a version like 1.2.3 or 1.2.3-beta.1.'

case "$(uname -s)" in
    Linux) os=linux os_name=Linux ;;
    Darwin) os=macos os_name=macOS ;;
    # Git Bash, MSYS2, and Cygwin on Windows.
    MINGW* | MSYS* | CYGWIN*)
        if [ -n "${version}" ]; then
            fail 'On Windows, install ProtoMap CLI in PowerShell:' \
                "  & ([scriptblock]::Create((irm ${scripts}/install.ps1))) -Version ${version}"
        fi
        fail 'On Windows, install ProtoMap CLI in PowerShell:' "  irm ${scripts}/install.ps1 | iex"
        ;;
    *) fail "Unsupported operating system: $(uname -s)." 'ProtoMap CLI supports Linux, macOS, and Windows.' ;;
esac
case "$(uname -m)" in
    x86_64 | amd64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) fail "Unsupported architecture: $(uname -m)." 'ProtoMap CLI supports AMD64 and ARM64.' ;;
esac
# A shell that runs under Rosetta on Apple silicon reports x86_64, and the arm64 build runs natively there.
if [ "${os}" = macos ] && [ "${arch}" = amd64 ] && [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" = 1 ]; then
    arch=arm64
fi
command -v curl > /dev/null 2>&1 || fail 'curl is required to install ProtoMap CLI. Install curl and try again.'
# Both print the checksum of standard input first: sha256sum on Linux, and shasum on macOS.
if command -v sha256sum > /dev/null 2>&1; then
    hash_file() { sha256sum < "$1"; }
elif command -v shasum > /dev/null 2>&1; then
    hash_file() { shasum -a 256 < "$1"; }
else
    fail 'Either sha256sum or shasum is required to verify downloads.' 'Install one and try again.'
fi

releases="${PROTOMAP_RELEASES_URL:-https://github.com/hounddogai/protomap/releases}"
releases="${releases%/}"
mirror="${PROTOMAP_RELEASES_MIRROR_URL-https://storage.googleapis.com/protomap-releases}"
mirror="${mirror%/}"
if [ -n "${version}" ]; then
    folder="download/${version}"
    release="ProtoMap CLI ${version}"
else
    folder='latest/download'
    release='the latest ProtoMap CLI release'
fi
asset="protomap-${os}-${arch}"

# Downloads SHA256SUMS to $sums, and this computer's build to $download, from the releases at $1. Prints nothing when
# both arrive, or else the HTTP status of the first that did not, 000 when no server answered, and its name. curl tries
# a server error or a timeout again, three times, waiting a second, then two, then four, since GitHub sometimes answers
# with one for a moment.
download_release() {
    for name in SHA256SUMS "${asset}"; do
        target="${download}"
        [ "${name}" != SHA256SUMS ] || target="${sums}"
        status="$(curl -sSL --retry 3 --connect-timeout 10 -o "${target}" -w '%{http_code}' "$1/${folder}/${name}")" ||
            status=000
        case "${status}" in
            2??) ;;
            *)
                printf '%s %s' "${status}" "${name}"
                return
                ;;
        esac
    done
}

say "${bold}Installing ProtoMap CLI...${reset}" ''
is_root=''
[ "$(id -u)" != 0 ] || is_root=1
if [ -n "${is_root}" ]; then
    directory="${PROTOMAP_INSTALL_DIR:-/usr/local/bin}"
else
    directory="${PROTOMAP_INSTALL_DIR:-${HOME}/.local/bin}"
fi
# A folder this user cannot write, such as /usr/local/bin for a user who is not root, would fail at the download.
{ mkdir -p "${directory}" 2> /dev/null && [ -w "${directory}" ]; } ||
    fail "Cannot write to $(shorten "${directory}")." 'Set PROTOMAP_INSTALL_DIR to a writable directory.'
# Download beside the destination and rename, so a failed download never replaces a working CLI.
download="$(mktemp "${directory}/.protomap.XXXXXX")"
sums="$(mktemp "${directory}/.protomap.XXXXXX")"
trap 'rm -f "${download}" "${sums}"' EXIT
source="${releases}"
failure="$(download_release "${releases}")"
# Both files come from one place, so they belong to the same release. GitHub answering that a file is missing settles
# it, and any other failure turns to the copy.
if [ -n "${failure}" ] && [ "${failure%% *}" != 404 ] && [ -n "${mirror}" ]; then
    say 'Could not download from GitHub. Trying the mirror on Google Cloud instead.' ''
    source="${mirror}"
    failure="$(download_release "${mirror}")"
fi
status="${failure%% *}" name="${failure#* }"
case "${status}" in
    '') ;;
    404)
        [ "${name}" != SHA256SUMS ] || fail "Cannot find ${release}." 'See releases at:' "  ${releases}"
        fail "There is no build for ${os_name} on ${arch} in ${release}." 'See releases at:' "  ${releases}"
        ;;
    000) fail 'Cannot download:' "  ${source}/${folder}/${name}" 'Check your network connection, then run this again.' ;;
    *) fail 'Cannot download:' "  ${source}/${folder}/${name}" "The server returned HTTP ${status}." ;;
esac

# SHA256SUMS lists each file as <checksum>  <name>, or <checksum> *<name> in binary mode.
expected="$(awk -v name="${asset}" '$2 == name || $2 == "*" name { print tolower($1); exit }' "${sums}")"
case "${expected}" in
    '' | *[!0-9a-f]*) fail "SHA256SUMS for ${release} does not contain a checksum for ${asset}." ;;
esac
actual="$(hash_file "${download}" | awk '{ print tolower($1) }')"
[ "${actual}" = "${expected}" ] ||
    fail "The downloaded file ${asset} failed checksum verification against SHA256SUMS." \
        'Your existing CLI installation was not modified.' \
        'Try again. If this persists, a network proxy or intermediary may be modifying downloads.'
chmod 755 "${download}"
# The release the download is, as the CLI tells it, such as `protomap 0.1.0`, which names its folder.
reported="$("${download}" --version 2> /dev/null | awk 'NR == 1 { print $NF }')" || reported=''
case "${reported}" in
    '' | *[!0-9A-Za-z.-]*) fail 'The downloaded ProtoMap CLI failed to run or did not report a version.' ;;
esac
cli="ProtoMap CLI ${reported}"
# The note on automatic updates for the summary.
updates=''
if [ -n "${is_root}" ]; then
    # For every user, a plain binary that only root changes, which never updates itself. It replaces what is there,
    # such as a link into root's own ~/.protomap that an earlier installer made, which other users could not run.
    mv -f "${download}" "${directory}/protomap"
    updates='Installed for all users (automatic updates disabled). To upgrade, re-run this script as root.'
else
    home="${HOME}/.protomap"
    mkdir -p "${home}/versions" "${home}/bin"
    staged="$(mktemp -d "${home}/versions/.protomap.XXXXXX")"
    trap 'rm -f "${download}" "${sums}"; rm -rf "${staged}"' EXIT
    chmod 755 "${staged}"
    mv -f "${download}" "${staged}/protomap"
    rm -rf "${home}/versions/${reported}"
    mv "${staged}" "${home}/versions/${reported}"
    # Each link is made beside its place and renamed over it, so a command never finds the CLI missing.
    link="${home}/bin/.protomap.link.$$"
    ln -s "../versions/${reported}/protomap" "${link}"
    mv -f "${link}" "${home}/bin/protomap"
    if [ "$(cd "${directory}" && pwd -P)" != "$(cd "${home}/bin" && pwd -P)" ]; then
        link="${directory}/.protomap.link.$$"
        ln -s "${home}/bin/protomap" "${link}"
        mv -f "${link}" "${directory}/protomap"
    fi
    # A given version stays until the user asks for another, so it turns automatic updates off, and installing the
    # latest release turns them on again. A release too old to have automatic updates refuses the command.
    if [ -n "${version}" ]; then
        if "${home}/bin/protomap" update --auto off > /dev/null 2>&1; then
            updates="Automatic updates are disabled; the CLI will stay on ${reported}."
            # An installer that runs this one briefly, such as ProtoMap Self-Hosted's, leaves the hint out.
            [ -n "${brief}" ] || updates="${updates} To re-enable them, run: protomap update --auto on"
        fi
    elif [ -f "${home}/settings.json" ] && grep -q '"automatic": false' "${home}/settings.json" &&
        "${home}/bin/protomap" update --auto on > /dev/null 2>&1; then
        updates='Automatic updates have been re-enabled.'
    fi
fi
rm -f "${sums}"
trap - EXIT
shown="$(shorten "${directory}")"
binary="$(shorten "${directory}/protomap")"
say "Downloaded and verified ${cli} for ${os_name} (${arch})." "Installed binary at ${binary}."
[ -z "${brief}" ] || printf '%s\n' "Installed ${cli} at ${binary}."
[ -z "${updates}" ] || printf '%s\n' "${updates}"

# Puts the folder on the PATH in the profile of the user's shell, and says how: zsh and fish do not read ~/.profile, and
# bash reads ~/.bashrc in Linux terminals, which start shells that are not login shells, and ~/.bash_profile in macOS's,
# which start them. Another shell's user adds the folder by hand.
case ":${PATH}:" in
    *":${directory}:"*)
        next='ProtoMap CLI is installed. Next:'
        # Another CLI before the folder on the PATH, such as one installed for every user in /usr/local/bin, runs
        # instead.
        found="$(command -v protomap 2> /dev/null)" || found=''
        if [ -n "${found}" ] && ! [ "${found}" -ef "${directory}/protomap" ]; then
            printf '%s\n' "Warning: Another ProtoMap CLI at $(shorten "${found}") takes precedence on your PATH." \
                "Remove it, or move ${shown} ahead of $(shorten "${found%/*}") in your PATH."
            next="ProtoMap CLI is installed. Once ${shown} takes precedence on your PATH:"
        fi
        ;;
    *)
        # The folder as the profile names it, under $HOME when it is there, so the line reads the same for every user.
        entry="${directory}"
        if [ -n "${HOME:-}" ]; then
            case "${directory}" in
                "${HOME}"/*) entry="\$HOME/${directory#"${HOME}/"}" ;;
            esac
        fi
        profile=''
        # A folder whose name the profile's quotes cannot hold goes on the PATH by hand.
        case "${directory}" in
            *[\"\`\\$]*) ;;
            *)
                case "${SHELL:-}" in
                    */zsh) profile="${ZDOTDIR:-${HOME}}/.zshrc" line="export PATH=\"${entry}:\$PATH\"" ;;
                    */bash)
                        profile="${HOME}/.bashrc"
                        [ "${os}" != macos ] || profile="${HOME}/.bash_profile"
                        line="export PATH=\"${entry}:\$PATH\""
                        ;;
                    */fish)
                        profile="${XDG_CONFIG_HOME:-${HOME}/.config}/fish/config.fish"
                        line="fish_add_path \"${entry}\""
                        ;;
                esac
                ;;
        esac
        if [ -n "${profile}" ] && [ -f "${profile}" ] && grep -Fqx "${line}" "${profile}"; then
            next='ProtoMap CLI is installed. Open a new terminal, then:'
        elif [ -n "${profile}" ] && mkdir -p "$(dirname "${profile}")" 2> /dev/null &&
            printf '\n# ProtoMap CLI\n%s\n' "${line}" >> "${profile}" 2> /dev/null; then
            printf '%s\n' "Added ${shown} to your PATH in $(shorten "${profile}")."
            next='ProtoMap CLI is installed. Open a new terminal, then:'
        else
            printf '%s\n' "Add ${shown} to your PATH, for example with this line in your shell's profile:" \
                "  export PATH=\"${entry}:\$PATH\""
            next='ProtoMap CLI is installed. Once it is on your PATH:'
        fi
        ;;
esac

say '' "${next}" '' \
    '  1. Log in to ProtoMap:' '' \
    "     ${bold}protomap login${reset}" '' \
    '     For self-hosted ProtoMap, add --server=<URL>.' '' \
    '  2. Add ProtoMap to your coding agent, such as Claude Code:' '' \
    "     ${bold}claude mcp add -s user protomap -- protomap mcp serve${reset}"
