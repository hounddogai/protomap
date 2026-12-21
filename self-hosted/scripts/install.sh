#!/usr/bin/env bash
#
# Installer for ProtoMap Self-Hosted: asks for each choice its options do not give, writes the installation's
# compose.yaml and its .env, with secrets and a setup key, to ~/.protomap/self-hosted/<name>, starts the services, and
# installs the latest ProtoMap CLI. It runs the same from any folder.

set -euo pipefail

color_bold=""
color_done=""
color_error=""
color_prompt=""
color_reset=""
if { [ -t 1 ] || [ -t 2 ]; } && [ "${TERM:-dumb}" != "dumb" ] && [ -z "${NO_COLOR:-}" ]; then
    color_bold=$'\033[1m'
    color_done=$'\033[0;32m'
    color_error=$'\033[0;31m'
    color_prompt=$'\033[1;35m'
    color_reset=$'\033[0m'
fi

# The CLI's data folder and the login in it, which trial installations write, as protomap login would.
cli_data_dir="${PROTOMAP_DATA_DIR:-${HOME}/.protomap}"
cli_login="${cli_data_dir}/login.json"

# Prints each argument as a line.
say() { printf '%s\n' "$@"; }
title() { printf '%s%s%s\n' "$color_bold" "$1" "$color_reset"; }
# Prints each argument as a line of an error, and stops.
fail() {
    printf '%sError:%s %s\n' "$color_error" "$color_reset" "$1" >&2
    shift
    [ "$#" -eq 0 ] || printf '%s\n' "$@" >&2
    exit 1
}

# $1 with the home folder written as ~, which reads shorter.
# The ~ is printed as is, for the reader.
# shellcheck disable=SC2088
shorten() {
    case "$1" in
        "${HOME}"/*) printf '~/%s' "${1#"${HOME}/"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

# This script's folder in a clone of the repository, found through any symbolic links to the script, so that the script
# runs the same from any folder and by any path. The clone's self-hosted folder has the compose.yaml it installs.
script="${BASH_SOURCE[0]:-}"
[ -f "$script" ] || fail "Run this script from a clone of the repository:" \
    "  git clone https://github.com/hounddogai/protomap.git" "  protomap/self-hosted/scripts/install.sh"
while [ -L "$script" ]; do
    link="$(readlink "$script")"
    case "$link" in
        /*) script="$link" ;;
        *) script="$(dirname "$script")/${link}" ;;
    esac
done
script_folder="$(cd "$(dirname "$script")" && pwd -P)"
release_compose="$(dirname "$script_folder")/compose.yaml"
scripts="$(shorten "$script_folder")"
# This user's installations, each in a folder named after its Docker Compose project, with its compose.yaml, its .env,
# and the backups uninstall.sh makes. No clone holds them, so the scripts of any clone find them.
installations="${HOME}/.protomap/self-hosted"

usage() {
    say "Usage: $0 [--trial | --production] [--port=PORT] [--dashboard-port=PORT] [--name=NAME]" \
        "       [--replace-login]" "" \
        "Installs ProtoMap Self-Hosted. Asks for any setting not passed as an option." "" \
        "  --trial                Bundled PostgreSQL, with the ProtoMap CLI set up" \
        "  --production           External PostgreSQL 18+. Its URL comes from PROTOMAP_DATABASE_URL," \
        "                         or the installer asks for it" \
        "  --port=PORT            The server's port [default: 3300]" \
        "  --dashboard-port=PORT  The job queue dashboard's port, on 127.0.0.1 only [default: 8801; if it is" \
        "                         taken, the installer asks for another]" \
        "  --name=NAME            The Docker Compose project name, which must be unused, and the name of the" \
        "                         installation's folder in ~/.protomap/self-hosted [default: protomap]" \
        "  --replace-login        With --trial, log the CLI in to this server without asking, even if it is" \
        "                         logged in to another server. The other login is backed up" "" \
        "PROTOMAP_DASHBOARD_PORT and COMPOSE_PROJECT_NAME also set the dashboard port and project name." \
        "When there is no input to read, such as in a script, every question takes its default answer." \
        "A CLI logged in to another server then stays logged in to it, unless --replace-login is passed."
}

# Whether the input ended, such as the answers that a script pipes in, so no question can be asked again.
is_input_closed=""

# Asks $1 and leaves the answer in REPLY, which is empty when there is no input. With $2 set to "secret", the answer is
# not shown as it is typed.
prompt() {
    REPLY=""
    if [ "${2:-}" = "secret" ]; then
        read -r -s -p "${color_prompt}$1${color_reset} " REPLY || is_input_closed=1
        say ""
    else
        read -r -p "${color_prompt}$1${color_reset} " REPLY || is_input_closed=1
    fi
}

# Says why an answer was rejected, so the question is asked again, or stops when the input ended.
reject_answer() {
    [ -z "$is_input_closed" ] || fail "$@"
    say "$@"
}

# Says $1, runs the command after it with its output kept aside, and says done, or failed with the output.
step() {
    local log status=0
    printf '%s... ' "$1"
    shift
    log="$(mktemp)"
    "$@" > "$log" 2>&1 < /dev/null || status=$?
    if [ "$status" -eq 0 ]; then
        say "${color_done}done${color_reset}"
    else
        say "${color_error}failed${color_reset}" ""
        cat "$log"
        say ""
    fi
    rm -f "$log"
    return "$status"
}

# Succeeds when the PostgreSQL URL $1 names a loopback host, such as localhost, which in ProtoMap's containers is the
# container itself. A user name or password holds no "@", "/", or "?" unless percent-encoded.
is_loopback_url() {
    local host="${1#*://}"
    host="${host%%[/?]*}"
    host="${host##*@}"
    case "$host" in
        "["*) host="${host%%]*}]" ;;
        *) host="${host%%[:,]*}" ;;
    esac
    case "$host" in
        localhost | localhost.* | 127.* | "[::1]") return 0 ;;
        *) return 1 ;;
    esac
}

# Prints why ProtoMap Self-Hosted cannot use the PostgreSQL URL $1, or nothing when it can.
database_url_problem() {
    case "$1" in
        *"'"*) say "Percent-encode single quotes in the URL." ;;
        *@*@* | *[\?\&]user=* | *[\?\&]password=*) say "Put credentials only before @ and percent-encode any @ in them." ;;
        postgres://*:*@*/* | postgresql://*:*@*/*)
            if is_loopback_url "$1"; then
                say "ProtoMap Self-Hosted runs in containers, where localhost does not reach this computer." \
                    "Use the database server's network address instead." \
                    "If PostgreSQL runs on this computer, it must also listen on that address" \
                    "and accept connections from Docker's networks."
            fi
            ;;
        *) say "Use a URL in the form postgres://USER:PASSWORD@HOST:PORT/DATABASE." ;;
    esac
}

# Prints why ProtoMap Self-Hosted cannot use port $1, or nothing when it can. A port that a program on this computer
# already accepts connections on, such as a development server, is in use. Browsers refuse to open the ports Chrome and
# Firefox block, such as 6000.
port_problem() {
    case "$1" in
        "" | *[!0-9]* | ??????*)
            say "Use a port from 1 to 65535."
            return
            ;;
    esac
    case "$1" in
        1 | 7 | 9 | 11 | 13 | 15 | 17 | 19 | 20 | 21 | 22 | 23 | 25 | 37 | 42 | 43 | 53 | 69 | 77 | 79 | 87 | \
            95 | 101 | 102 | 103 | 104 | 109 | 110 | 111 | 113 | 115 | 117 | 119 | 123 | 135 | 137 | 139 | 143 | \
            161 | 179 | 389 | 427 | 465 | 512 | 513 | 514 | 515 | 526 | 530 | 531 | 532 | 540 | 548 | 554 | 556 | \
            563 | 587 | 601 | 636 | 989 | 990 | 993 | 995 | 1719 | 1720 | 1723 | 2049 | 3659 | 4045 | 4190 | 5060 | \
            5061 | 6000 | 6566 | 6665 | 6666 | 6667 | 6668 | 6669 | 6679 | 6697 | 10080)
            say "Browsers refuse to open port $1. Choose another port."
            return
            ;;
    esac
    if [ "$1" -lt 1 ] || [ "$1" -gt 65535 ]; then
        say "Use a port from 1 to 65535."
    elif (exec 3<> "/dev/tcp/localhost/$1") 2> /dev/null; then
        say "Port $1 is in use. Stop the program that uses it, or choose another port."
    fi
}

# Prints why ProtoMap Self-Hosted cannot use the Docker Compose project name $1, or nothing when it can. Containers and
# volumes are named after the project, so a name another installation uses, even a stopped one, would put this one's
# settings on its containers and its database, and its scripts would act on both.
project_problem() {
    # Bash 3.2 matches ranges such as a-z by the locale's collation, which puts capitals among them.
    local folders option="" LC_ALL=C
    case "$1" in
        "" | [!a-z0-9]* | *[!a-z0-9_-]*)
            say "Use a name of lowercase letters, digits, hyphens, and underscores that starts with a letter or digit."
            return
            ;;
    esac
    [ "$1" = protomap ] || option=" --name=$1"
    if [ -e "${installations}/$1/.env" ] || [ -L "${installations}/$1/.env" ]; then
        say "ProtoMap Self-Hosted \"$1\" is already installed in $(shorten "${installations}/$1")." \
            "To upgrade it, run ${scripts}/upgrade.sh${option}." \
            "To start over, run ${scripts}/uninstall.sh${option}," "then ${scripts}/install.sh${option}."
        return
    fi
    folders="$(docker ps --all --filter "label=com.docker.compose.project=$1" \
        --format '{{ .Label "com.docker.compose.project.working_dir" }}' | sort -u | tr '\n' ' ')"
    if [ -n "$folders" ]; then
        say "Docker already has containers for the project \"$1\", from the installation in ${folders% }."
    elif [ -n "$(docker volume ls --quiet --filter "label=com.docker.compose.project=$1")" ]; then
        say "An earlier installation left Docker volumes for the project \"$1\", such as its database."
    else
        return 0
    fi
    say "Choose another name for this installation with --name=NAME, such as --name=$1-2." \
        "If that installation and its data are no longer needed, remove both with:" \
        "  docker compose --project-name $1 down --volumes"
}


# Whether every server of the installation turns healthy within its health check's time, rather than exiting or being
# restarted, as one that cannot reach its database is.
servers_become_healthy() {
    local containers states counts first=""
    for _ in $(seq 80); do
        # The project's server containers, without one-off ones that `docker compose run` left.
        containers="$(docker ps --all --quiet --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" \
            --filter label=com.docker.compose.service=server --filter label=com.docker.compose.oneoff=False)"
        [ -n "$containers" ] || return 1
        # shellcheck disable=SC2086 # One container ID a line, each a word.
        states="$(docker inspect --format \
            '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}} {{.RestartCount}}' $containers)" ||
            return 1
        grep -qv '^running healthy ' <<< "$states" || return 0
        counts="$(awk '{ print $NF }' <<< "$states")"
        [ -n "$first" ] || first="$counts"
        if grep -qE '^(exited|dead|restarting)|unhealthy' <<< "$states" || [ "$counts" != "$first" ]; then
            return 1
        fi
        sleep 3
    done
    return 1
}

# Starts $1 servers, with the database they need, and once they are healthy, $2 workers and the proxy, passing the rest
# of the arguments to `docker compose up`. Docker Compose would wait without end for servers that keep failing as they
# start before it starts the services that need them, so the servers start alone first.
start_services() {
    local servers="$1" workers="$2"
    shift 2
    docker compose up --detach "$@" --scale "server=${servers}" server || return
    servers_become_healthy || { echo "The servers did not become healthy."; return 1; }
    docker compose up --detach --wait --wait-timeout 300 --no-deps "$@" --scale "worker=${workers}" worker proxy
}

# Prints $1 random bytes, base64url-encoded without padding or newlines.
generate_secret() {
    if command -v openssl > /dev/null 2>&1; then
        openssl rand -base64 "$1" | tr -d '\n=' | tr '+/' '-_'
    else
        head -c "$1" /dev/urandom | base64 | tr -d '\n=' | tr '+/' '-_'
    fi
}

# Prints a random UUID.
generate_uuid() {
    local hex
    hex="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    printf '%s-%s-4%s-a%s-%s\n' "${hex:0:8}" "${hex:8:4}" "${hex:13:3}" "${hex:17:3}" "${hex:20:12}"
}

# Prints the SHA-256 of $1 in lowercase hexadecimal.
hash_secret() {
    if command -v openssl > /dev/null 2>&1; then
        printf '%s' "$1" | openssl dgst -sha256 -r | awk '{ print $1 }'
    elif command -v sha256sum > /dev/null 2>&1; then
        printf '%s' "$1" | sha256sum | awk '{ print $1 }'
    elif command -v shasum > /dev/null 2>&1; then
        printf '%s' "$1" | shasum -a 256 | awk '{ print $1 }'
    else
        fail "openssl, sha256sum, or shasum is required."
    fi
}

# Prints the release of ProtoMap Self-Hosted that compose.yaml runs, from its image's label. Run after the image is
# pulled.
server_release() {
    local images image
    images="$(docker compose config --images)"
    image="$(grep -m 1 'hounddogai/protomap-self-hosted' <<< "$images")" ||
        fail "compose.yaml does not run hounddogai/protomap-self-hosted."
    docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.version" }}' "$image"
}

# Installs the latest ProtoMap CLI, which then updates itself, since the server expects the latest CLI. It replaces the
# CLI found on PATH, or else installs to ~/.local/bin, which the CLI's installer puts on the PATH in the profile of the
# user's shell, and says where it went. So does a CLI in a folder this user cannot write, such as /usr/local/bin after
# an install as root. The server runs without the CLI, so a failure only says how to install it later. Leaves in
# cli_installed whether it is installed, and in cli_ready whether `protomap` runs it in this terminal. Keep it in step
# with upgrade.sh.
install_cli() {
    local existing directory
    cli_installed=""
    cli_ready=""
    existing="$(command -v protomap || true)"
    directory="${existing:+$(dirname "$existing")}"
    if [ -n "$directory" ] && [ ! -w "$directory" ]; then
        say "This user cannot replace the ProtoMap CLI in $(shorten "$directory")."
        directory=""
    fi
    directory="${directory:-${HOME}/.local/bin}"
    # The folders the CLI's installer creates are for everyone to read, whatever the caller's umask.
    if ! (
        umask 022
        curl -fsSL https://protomap.ai/install.sh | PROTOMAP_INSTALL_DIR="$directory" PROTOMAP_INSTALL_BRIEF=1 sh
    ) || ! "${directory}/protomap" --version > /dev/null 2>&1; then
        printf '%sWarning:%s Cannot install the ProtoMap CLI. Install it with:\n' "$color_error" "$color_reset" >&2
        printf '  curl -fsSL https://protomap.ai/install.sh | sh\n' >&2
        return 0
    fi
    cli_installed=1
    # Outside the PATH of this terminal, the CLI runs in the next one, which reads the profile it went on the PATH in.
    # On it, the CLI runs here unless another comes first, which the CLI's installer warns of.
    hash -r
    case ":${PATH}:" in
        *":${directory}:"*) [ ! "$(command -v protomap)" -ef "${directory}/protomap" ] || cli_ready=1 ;;
    esac
}

install_type=""
port=""
dashboard_port="${PROTOMAP_DASHBOARD_PORT:-}"
name="${COMPOSE_PROJECT_NAME:-}"
is_login_replaced=""
for option in "$@"; do
    case "$option" in
        --trial) install_type=1 ;;
        --production) install_type=2 ;;
        --port=*) port="${option#--port=}" ;;
        --dashboard-port=*) dashboard_port="${option#--dashboard-port=}" ;;
        --name=*) name="${option#--name=}" ;;
        --replace-login) is_login_replaced=1 ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "Unknown option: ${option}" "$(usage)" ;;
    esac
done

env_temp=""
trap '[ -z "$env_temp" ] || rm -f "$env_temp"' EXIT

title "Installing ProtoMap Self-Hosted..."
command -v docker > /dev/null 2>&1 ||
    fail "Docker is required but was not found." "Install Docker first: https://docs.docker.com/get-docker/"
docker compose version > /dev/null 2>&1 ||
    fail "Docker Compose v2 is required but was not found." "Update Docker, or install Docker Compose."
command -v curl > /dev/null 2>&1 || fail "curl is required to install the ProtoMap CLI."
docker ps > /dev/null 2>&1 ||
    fail "Docker is not running, or this user cannot use it." "Start Docker, then run ${scripts}/install.sh again."
[ -f "$release_compose" ] || fail "${release_compose} is missing. Clone the repository again."
name="${name:-protomap}"
problem="$(project_problem "$name")"
[ -z "$problem" ] || fail "$problem"
installation="${installations}/${name}"
name_option=""
[ "$name" = protomap ] || name_option=" --name=${name}"

if [ -z "$install_type" ]; then
    say "" "Choose an installation:" \
        "  1) Trial       Bundled PostgreSQL, with the ProtoMap CLI set up" \
        "  2) Production  External PostgreSQL (version 18+)" ""
    while :; do
        prompt "Choose 1 or 2 [default: 1]:"
        install_type="${REPLY:-1}"
        case "$install_type" in
            1 | 2) break ;;
            *) reject_answer "Enter 1 or 2." ;;
        esac
    done
fi
if [ -n "$port" ]; then
    problem="$(port_problem "$port")"
    [ -z "$problem" ] || fail "$problem"
else
    while :; do
        prompt "Server port [default: 3300]:"
        port="${REPLY:-3300}"
        problem="$(port_problem "$port")"
        [ -n "$problem" ] || break
        reject_answer "$problem"
    done
fi
# The dashboard is secondary, so when its default port is taken, the question offers the next free one.
if [ -n "$dashboard_port" ]; then
    problem="$(port_problem "$dashboard_port")"
    [ "$dashboard_port" != "$port" ] || problem="The server uses port ${port}. Choose another port."
    [ -z "$problem" ] || fail "$problem"
else
    dashboard_port=8801
    problem="$(port_problem "$dashboard_port")"
    [ "$dashboard_port" != "$port" ] || problem="The server uses port ${port}."
    if [ -n "$problem" ]; then
        free=8802
        while [ -n "$(port_problem "$free")" ] || [ "$free" = "$port" ]; do
            free=$((free + 1))
        done
        say "$problem"
        while :; do
            prompt "Job queue dashboard port [default: ${free}]:"
            dashboard_port="${REPLY:-$free}"
            problem="$(port_problem "$dashboard_port")"
            [ "$dashboard_port" != "$port" ] || problem="The server uses port ${port}. Choose another port."
            [ -n "$problem" ] || break
            reject_answer "$problem"
        done
    fi
fi
database_url=""
if [ "$install_type" = "2" ] && [ -n "${PROTOMAP_DATABASE_URL:-}" ]; then
    database_url="$PROTOMAP_DATABASE_URL"
    problem="$(database_url_problem "$database_url")"
    [ -z "$problem" ] || fail "ProtoMap Self-Hosted cannot use PROTOMAP_DATABASE_URL." "$problem"
elif [ "$install_type" = "2" ]; then
    say "" "Enter the PostgreSQL URL, in this form:" "  postgres://USER:PASSWORD@HOST:PORT/DATABASE" ""
    while :; do
        prompt "PostgreSQL URL:" secret
        database_url="$REPLY"
        problem="$(database_url_problem "$database_url")"
        [ -n "$problem" ] || break
        reject_answer "$problem"
    done
fi
url="http://localhost:${port}"

# A trial logs the CLI in to this server. A login to another server, such as ProtoMap's cloud, is replaced only when
# the user agrees, and is then kept in a backup, which uninstall.sh puts back.
previous_url=""
[ ! -e "$cli_login" ] || previous_url="$(sed -n 's/.*"url":"\([^"]*\)".*/\1/p' "$cli_login")"
has_other_login=""
if [ -e "$cli_login" ] && [ "$previous_url" != "$url" ]; then
    has_other_login=1
fi
if [ "$install_type" = "1" ] && [ -n "$has_other_login" ] && [ -z "$is_login_replaced" ]; then
    say "" "The ProtoMap CLI is logged in to ${previous_url:-another server}."
    while :; do
        prompt "Log the CLI in to this server instead, and back up its current login? [y/N]:"
        case "${REPLY:-n}" in
            y | Y | yes | YES) is_login_replaced=1 && break ;;
            n | N | no | NO) break ;;
            *) reject_answer "Enter y or n." ;;
        esac
    done
fi
if [ "$install_type" != "1" ]; then
    is_login_replaced=""
elif [ -z "$has_other_login" ]; then
    is_login_replaced=1
fi
login_backup=""
if [ -n "$is_login_replaced" ] && [ -e "$cli_login" ]; then
    login_backup="${cli_login}.backup.$(date +%Y%m%d-%H%M%S)"
fi

setup_key="$(generate_secret 32)"
api_key=""
api_key_id=""
if [ -n "$is_login_replaced" ]; then
    # The CLI on this computer acts as the owner with this key once setup creates the owner. The server keeps only its
    # hash.
    api_key="hd_$(generate_secret 32)"
    api_key_id="$(generate_uuid)"
fi
umask 077
mkdir -p "$installation"
cd "$installation"
cp "$release_compose" compose.yaml
# The installation's definition of the services, rather than any that the shell names.
export COMPOSE_FILE="${installation}/compose.yaml"
env_temp="$(mktemp "${installation}/.env.tmp.XXXXXX")"
{
    printf '# Generated by install.sh. Keep this file private: it contains secrets.\n\n'
    printf 'PROTOMAP_SETUP_KEY=%s\n' "$setup_key"
    printf 'PROTOMAP_ADMIN_PASSWORD=%s\n' "$(generate_secret 32)"
    printf 'PROTOMAP_SECRET_KEY=%s\n' "$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
    printf 'PROTOMAP_DB_API_PASSWORD=%s\n' "$(generate_secret 32)"
    printf 'PROTOMAP_DB_WORKER_PASSWORD=%s\n' "$(generate_secret 32)"
    printf 'PROTOMAP_PORT=%s\n' "$port"
    printf 'PROTOMAP_DASHBOARD_PORT=%s\n' "$dashboard_port"
    printf '# The Docker Compose project, which names the containers and volumes.\n'
    printf 'COMPOSE_PROJECT_NAME=%s\n\n' "$name"
    if [ "$install_type" = "1" ]; then
        printf 'COMPOSE_PROFILES=postgres\n'
        printf 'POSTGRES_USER=protomap\n'
        printf 'POSTGRES_PASSWORD=%s\n' "$(generate_secret 32)"
        printf 'POSTGRES_DB=protomap\n'
        # Compose expands these references when it reads the file.
        # shellcheck disable=SC2016
        printf '%s\n' 'PROTOMAP_DATABASE_TARGET=postgres:5432/${POSTGRES_DB}' \
            'PROTOMAP_DATABASE_URL=postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD}@${PROTOMAP_DATABASE_TARGET}'
    else
        printf "PROTOMAP_DATABASE_TARGET='%s'\n" "${database_url#*@}"
        printf "PROTOMAP_DATABASE_URL='%s'\n" "$database_url"
    fi
    if [ -n "$api_key" ]; then
        printf '\nPROTOMAP_INITIAL_API_KEY_ID=%s\n' "$api_key_id"
        printf 'PROTOMAP_INITIAL_API_KEY_HASH=%s\n' "$(hash_secret "$api_key")"
    fi
    if [ -n "$login_backup" ] && [ -n "$has_other_login" ]; then
        printf '\n# The CLI login that this installation replaced, which uninstall.sh puts back.\n'
        printf "PROTOMAP_CLI_LOGIN_BACKUP='%s'\n" "$login_backup"
    fi
} > "$env_temp"
mv "$env_temp" .env
env_temp=""

say "" "Created $(shorten "$installation")/.env with secrets and a one-time setup key (keep it safe)."
# Docker Compose takes these from the environment before .env, so the commands below use this installation's.
export COMPOSE_PROJECT_NAME="$name" PROTOMAP_PORT="$port" PROTOMAP_DASHBOARD_PORT="$dashboard_port"

say ""
step "Pulling images" docker compose pull --quiet ||
    fail "Cannot pull images." "Fix the error above." \
        "Then run ${scripts}/uninstall.sh${name_option} and ${scripts}/install.sh${name_option}."
if ! step "Starting ProtoMap Self-Hosted" start_services 1 1; then
    # The services' states and the server's last log lines, which say why it did not start, such as a database it
    # cannot reach.
    docker compose ps --all || true
    say "" "Last server log lines:"
    docker compose logs --no-log-prefix --tail 15 server || true
    say ""
    hint="Fix the error above."
    [ "$install_type" = "1" ] || hint="Fix the error above, for example in the PostgreSQL URL."
    fail "ProtoMap Self-Hosted did not start." "$hint" \
        "Then run ${scripts}/uninstall.sh${name_option} and ${scripts}/install.sh${name_option}."
fi
release="$(server_release)"
say "ProtoMap Self-Hosted ${release} is now running at ${url}."
# The login's key exists only here until it is saved, so it is saved before the CLI is installed.
if [ -n "$is_login_replaced" ]; then
    mkdir -p "$cli_data_dir"
    chmod 700 "$cli_data_dir"
    # The CLI acts as the owner that setup creates next, in place of any login it has, which is kept in a backup.
    if [ -n "$login_backup" ]; then
        mv "$cli_login" "$login_backup"
        say "Backed up the CLI's login for ${previous_url:-another server} to ${login_backup}."
    fi
    printf '{"url":"%s","api_key":"%s","key_id":"%s"}\n' "$url" "$api_key" "$api_key_id" > "$cli_login"
    say "Logged the ProtoMap CLI in to ${url}."
fi
install_cli

say "" "ProtoMap Self-Hosted is installed. Next:" ""
if [ -t 1 ]; then
    say "  1. Open ${url} and enter this one-time setup key:" "" "     ${color_bold}${setup_key}${color_reset}" ""
else
    say "  1. Open ${url} and enter the one-time setup key" \
        "     (PROTOMAP_SETUP_KEY in $(shorten "$installation")/.env)." ""
fi
say "     Then create your organization and your Owner account." ""
if [ -n "$is_login_replaced" ]; then
    if [ -z "$cli_installed" ]; then
        say "  2. Install the ProtoMap CLI, open a new terminal, and scan a repository:"
    elif [ -n "$cli_ready" ]; then
        say "  2. Scan a repository:"
    else
        say "  2. Open a new terminal and scan a repository:"
    fi
else
    if [ -z "$cli_installed" ]; then
        say "  2. Install the ProtoMap CLI, open a new terminal, log in to ProtoMap Self-Hosted," \
            "     and scan a repository:"
    elif [ -n "$cli_ready" ]; then
        say "  2. Log in to ProtoMap Self-Hosted, and scan a repository:"
    else
        say "  2. Open a new terminal, log in to ProtoMap Self-Hosted, and scan a repository:"
    fi
    [ -z "$has_other_login" ] || say "     (Logging in replaces the CLI's login to ${previous_url:-another server}.)"
fi
say ""
[ -n "$cli_installed" ] || say "     ${color_bold}curl -fsSL https://protomap.ai/install.sh | sh${color_reset}"
[ -n "$is_login_replaced" ] || say "     ${color_bold}protomap login --server=${url}${color_reset}"
say "     ${color_bold}protomap scan /path/to/repository${color_reset}"
