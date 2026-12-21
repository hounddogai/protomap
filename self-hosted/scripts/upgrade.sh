#!/usr/bin/env bash
#
# Interactive upgrade for ProtoMap Self-Hosted: keeps the configuration and data, migrates the database to the release
# PROTOMAP_VERSION names, the latest by default, and installs the latest ProtoMap CLI. It moves an
# installation in ~/.protomap/self-hosted to the compose.yaml of the clone it is in, and runs the same from any folder.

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
# runs the same from any folder and by any path. The clone's self-hosted folder has the compose.yaml it upgrades to.
script="${BASH_SOURCE[0]:-}"
[ -f "$script" ] || fail "Run this script from a clone of the repository:" \
    "  git clone https://github.com/hounddogai/protomap.git" "  protomap/self-hosted/scripts/upgrade.sh"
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
    say "Usage: $0 [--name=NAME]" "" \
        "Upgrades ProtoMap Self-Hosted to the latest release, or the one PROTOMAP_VERSION in its .env names," \
        "keeping its configuration and data, and installs the latest ProtoMap CLI." "" \
        "  --name=NAME  The installation to upgrade, by its Docker Compose project name. Needed only when" \
        "               ~/.protomap/self-hosted holds several"
}

# Leaves in installation the folder of the installation named $1, or else of this user's only one, or nothing when
# there is none. Stops when several are installed and none is named. Keep it in step with uninstall.sh.
find_installation() {
    # Bash 3.2 matches ranges such as a-z by the locale's collation, which puts capitals among them.
    local env names="" LC_ALL=C
    installation=""
    if [ -n "$1" ]; then
        case "$1" in
            [!a-z0-9]* | *[!a-z0-9_-]*) fail "No installation can be named \"$1\"." ;;
        esac
        if [ -e "${installations}/$1/.env" ] || [ -L "${installations}/$1/.env" ]; then
            installation="${installations}/$1"
        fi
        return 0
    fi
    for env in "${installations}"/*/.env; do
        [ -e "$env" ] || [ -L "$env" ] || continue
        [ -z "$installation" ] || names="${names}, "
        installation="$(dirname "$env")"
        names="${names}$(basename "$installation")"
    done
    case "$names" in
        *,*) fail "$(shorten "$installations") holds several installations: ${names}." \
            "Choose one with --name=NAME." ;;
    esac
}

# Prints each ProtoMap Self-Hosted installation that Docker has from outside this user's installations, such as another
# user's, as its Docker Compose project and the folder it was installed from. The image a container was created from
# keeps its name even after its tag moves to a newer image. Keep it in step with uninstall.sh.
other_installations() {
    local containers image project folder
    local format='{{ .Config.Image }} {{ index .Config.Labels "com.docker.compose.project" }} '
    format+='{{ index .Config.Labels "com.docker.compose.project.working_dir" }}'
    containers="$(docker ps --all --quiet --filter label=com.docker.compose.service=server)" || return 0
    [ -n "$containers" ] || return 0
    # Each container ID is a word of its own.
    # shellcheck disable=SC2086
    docker inspect --format "$format" $containers |
        while read -r image project folder; do
            case "$image" in
                hounddogai/protomap-self-hosted | hounddogai/protomap-self-hosted[:@]*) ;;
                *) continue ;;
            esac
            case "$folder" in "${installations}"/*) continue ;; esac
            printf '  "%s", from %s\n' "$project" "$folder"
        done | sort -u
}

# Asks the yes or no question $1, with $2, y or n, as the answer for no input, which the prompt capitalizes, and
# succeeds for yes.
confirm() {
    local choices="[y/N]"
    [ "$2" = n ] || choices="[Y/n]"
    REPLY=""
    read -r -p "${color_prompt}$1 ${choices}:${color_reset} " REPLY || true
    case "${REPLY:-$2}" in
        y | Y | yes | YES) return 0 ;;
        *) return 1 ;;
    esac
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

# Shows the services' states and the server's last log lines, which say why it did not start, such as a database it
# cannot reach.
show_server_log() {
    docker compose ps --all || true
    say "" "Last server log lines:"
    docker compose logs --no-log-prefix --tail 15 server || true
    say ""
}

# Prints the release of ProtoMap Self-Hosted that the clone's compose.yaml runs, from its image's label. Run after the
# image is pulled.
server_release() {
    local images image
    images="$(docker compose "${release_options[@]}" config --images)"
    image="$(grep -m 1 'hounddogai/protomap-self-hosted' <<< "$images")" ||
        fail "${release_compose} does not run hounddogai/protomap-self-hosted."
    docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.version" }}' "$image"
}

# Read the last assignment in the format install.sh writes. Never execute .env as shell code.
setting() {
    local value
    value="$(sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$1[[:space:]]*=[[:space:]]*//p" .env | tail -n 1)"
    value="${value%$'\r'}"
    case "$value" in
        \'*\' | \"*\") value="${value:1:${#value}-2}" ;;
    esac
    printf '%s' "$value"
}

# Prints the release the running server container runs, or nothing when there is none.
running_release() {
    local containers
    containers="$(docker compose ps --all --quiet server)"
    [ -n "$containers" ] || return 0
    docker inspect --format '{{ index .Config.Labels "org.opencontainers.image.version" }}' "${containers%%$'\n'*}"
}

# Succeeds when release $1 is older than release $2. A release is a version such as 1.2.3, or 1.2.3-beta.1 for a
# pre-release, which is older than 1.2.3. Anything else, such as no release, is older than none, and so is one of two
# pre-releases of the same version. Only shell arithmetic compares them, since sort -V is not on every system.
is_older_release() {
    local older="$1" newer="$2" a b
    is_release "$older" && is_release "$newer" || return 1
    a="${older%%-*}." b="${newer%%-*}."
    while [ -n "$a" ]; do
        if [ "${a%%.*}" -ne "${b%%.*}" ]; then
            [ "${a%%.*}" -lt "${b%%.*}" ]
            return
        fi
        a="${a#*.}" b="${b#*.}"
    done
    [ "$older" != "${older%%-*}" ] && [ "$newer" = "${newer%%-*}" ]
}

# Succeeds when $1 is a release: three numbers separated by dots, and maybe a pre-release after a hyphen.
is_release() {
    case "${1%%-*}" in
        *[!0-9.]* | .* | *. | *..* | *.*.*.*) return 1 ;;
        *.*.*) return 0 ;;
        *) return 1 ;;
    esac
}

# Installs the latest ProtoMap CLI, which then updates itself, since the server expects the latest CLI. It replaces the
# CLI found on PATH, or else installs to ~/.local/bin, which the CLI's installer puts on the PATH in the profile of the
# user's shell, and says where it went. So does a CLI in a folder this user cannot write, such as /usr/local/bin after
# an install as root. The server runs without the CLI, so a failure only says how to install it later. Keep it in step
# with install.sh.
install_cli() {
    local existing directory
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
    fi
}

# The folder of the compose.yaml that created a container, as the shell that ran Docker Compose named it.
WORKING_DIR_LABEL='{{ index .Config.Labels "com.docker.compose.project.working_dir" }}'

# Stops when the containers of this installation's Docker Compose project were created from another folder, which is
# another installation's, so acting on them would change or delete its data. Folders compare by their real paths, so
# a symbolic link to this folder is this folder. A folder that no longer exists is this installation's, moved or
# renamed, only when the user says so. Keep it in step with uninstall.sh.
check_project_folder() {
    local containers folders working_dir recorded
    containers="$(docker compose ps --all --quiet)" ||
        fail "Cannot list the containers of ProtoMap Self-Hosted." \
            "Fix the error above, then run ${scripts}/upgrade.sh${name_option} again."
    [ -n "$containers" ] || return 0
    # Each container ID is a word of its own.
    # shellcheck disable=SC2086
    folders="$(docker inspect --format "$WORKING_DIR_LABEL" $containers | sort -u)"
    while IFS= read -r working_dir <&3; do
        recorded="$(cd "$working_dir" 2> /dev/null && pwd -P)" || recorded=""
        if [ -n "$recorded" ] && [ "$recorded" != "$(pwd -P)" ]; then
            fail "The Docker Compose project \"${COMPOSE_PROJECT_NAME}\" belongs to the installation in" \
                "${working_dir}, not the one in ${shown}. Nothing was changed."
        fi
        [ -z "$recorded" ] || continue
        say "" "The Docker Compose project \"${COMPOSE_PROJECT_NAME}\" was installed from ${working_dir}," \
            "and that folder no longer exists."
        REPLY=""
        read -r -p "${color_prompt}Was that installation moved to ${shown}? [y/N]:${color_reset} " || true
        case "${REPLY:-n}" in
            y | Y | yes | YES) ;;
            *)
                fail "Nothing was changed." \
                    "Run ${scripts}/upgrade.sh${name_option} again, and answer y if that installation was moved."
                ;;
        esac
    done 3<<< "$folders"
}

# Whether every server of the installation turns healthy within its health check's time, rather than exiting or being
# restarted, as the previous release is in a database a newer one migrated.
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

# Moves the server and the worker aside and migrates the database with the pulled release.
migrate_database() {
    docker compose stop proxy server worker || return
    docker compose run --rm --no-TTY migrate
}

name=""
for option in "$@"; do
    case "$option" in
        --name=*) name="${option#--name=}" ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "Unknown option: ${option}" "$(usage)" ;;
    esac
done

title "Upgrading ProtoMap Self-Hosted..."
command -v docker > /dev/null 2>&1 ||
    fail "Docker is required but was not found." "Install Docker first: https://docs.docker.com/get-docker/"
docker compose version > /dev/null 2>&1 ||
    fail "Docker Compose v2 is required but was not found." "Update Docker, or install Docker Compose."
command -v curl > /dev/null 2>&1 || fail "curl is required to install the ProtoMap CLI."
[ -f "$release_compose" ] || fail "${release_compose} is missing. Clone the repository again."
find_installation "$name"
if [ -z "$installation" ]; then
    missing="No ProtoMap Self-Hosted installation found in $(shorten "$installations")."
    [ -z "$name" ] ||
        missing="No ProtoMap Self-Hosted installation named \"${name}\" found in $(shorten "$installations")."
    others="$(other_installations)" || others=""
    [ -z "$others" ] || fail "$missing" "Docker has ProtoMap Self-Hosted containers that were installed elsewhere:" \
        "$others" "To upgrade one, run this script as the user who installed it."
    fail "$missing" "To install ProtoMap Self-Hosted, run ${scripts}/install.sh${name:+ --name=${name}}."
fi
name="$(basename "$installation")"
name_option=""
[ "$name" = protomap ] || name_option=" --name=${name}"
shown="$(shorten "$installation")"
cd "$installation"
# This installation's Docker Compose project, which install.sh writes to .env, and its definition of the services.
# Docker Compose would take those that the shell sets first, which may name another installation.
project="$(setting COMPOSE_PROJECT_NAME)"
export COMPOSE_PROJECT_NAME="${project:-${name}}"
export COMPOSE_FILE="${installation}/compose.yaml"
check_project_folder

say "" "ProtoMap Self-Hosted is unavailable during database migration." "Back up your database first if needed."
# Docker Compose reads PROTOMAP_VERSION from the environment before .env, but the next 'docker compose up' without it
# would run the release .env names again, and migrate the database to it.
pinned="$(setting PROTOMAP_VERSION)"
if [ -n "${PROTOMAP_VERSION:-}" ] && [ "$PROTOMAP_VERSION" != "${pinned:-latest}" ]; then
    say "" "PROTOMAP_VERSION=${PROTOMAP_VERSION} is set in the shell, but not in ${shown}/.env." \
        "A later 'docker compose up' would run ${pinned:-the latest release} instead." \
        "To stay on ${PROTOMAP_VERSION}, cancel, set PROTOMAP_VERSION=${PROTOMAP_VERSION} in ${shown}/.env," \
        "and run ${scripts}/upgrade.sh${name_option} again."
fi
say ""
confirm "Upgrade ProtoMap Self-Hosted?" y || {
    say "" "Upgrade cancelled. Nothing was changed."
    exit 0
}

say ""
# Through 0.15.0 the server and worker shared the owner's URL. Compose needs their new settings even to pull
# images. Stage them privately until we know this is an upgrade, keeping any settings from an earlier attempt.
release_env="${installation}/.env"
for key in PROTOMAP_DATABASE_TARGET PROTOMAP_DB_API_PASSWORD PROTOMAP_DB_WORKER_PASSWORD; do
    [ -z "$(setting "$key")" ] || continue
    if [ "$release_env" = "${installation}/.env" ]; then
        release_env="$(mktemp "${installation}/.env.upgrade.XXXXXX")"
        trap 'rm -f "$release_env"' EXIT
        cat .env > "$release_env"
        printf '\n' >> "$release_env"
    fi
    if [ "$key" = PROTOMAP_DATABASE_TARGET ]; then
        owner_url="$(setting PROTOMAP_DATABASE_URL)"
        case "$owner_url" in
            postgres://*:*@*/* | postgresql://*:*@*/*) target="${owner_url#*@}" ;;
            *) target="" ;;
        esac
        # Keep Compose's database-name expansion for the bundled database. The installer single-quotes external
        # URLs, including their connection options. Never copy user information into the shared target.
        case "$target" in
            "postgres:5432/\${POSTGRES_DB}") ;;
            *@* | *"'"* | *[\?\&]user=* | *[\?\&]password=* | *"\${"*) target="" ;;
            ?*/?*) target="'${target}'" ;;
            *) target="" ;;
        esac
        [ -n "$target" ] || fail "Cannot determine the database host and path from PROTOMAP_DATABASE_URL." \
            "Set PROTOMAP_DATABASE_TARGET in ${shown}/.env to HOST:PORT/DATABASE with any connection options," \
            "without a username or password. Then run the upgrade again."
        printf '%s=%s\n' "$key" "$target" >> "$release_env"
    else
        password="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
        printf '%s=%s\n' "$key" "$password" >> "$release_env"
    fi
done
release_options=(--env-file "$release_env" --file "$release_compose" --project-directory "$installation")
# The images of the clone's definition of the services, which becomes the installation's once its release is known to
# be no older than the running one.
step "Pulling images" docker compose "${release_options[@]}" pull --quiet ||
    fail "Cannot pull images." "Fix the error above, then run ${scripts}/upgrade.sh${name_option} again."
from="$(running_release)"
release="$(server_release)"
# An older release may not read what a later one wrote, such as its database schema.
if [ -n "$from" ] && is_older_release "$release" "$from"; then
    fail "ProtoMap Self-Hosted ${release} is older than the running version (${from})." "Nothing was changed." \
        "Set PROTOMAP_VERSION in ${shown}/.env to ${from} or later." \
        "To go back to an earlier version, set PROTOMAP_VERSION to it first, then restore a database" \
        "backup made while it was running into an empty database, as the README's Upgrade section says."
fi
# A pinned legacy image still needs the old definition and its original credentials.
if [ "$from" != "$release" ] || [ "$release_env" = "${installation}/.env" ]; then
    if [ "$release_env" != "${installation}/.env" ]; then
        mv "$release_env" .env
        trap - EXIT
    fi
    # Keep the running release's definition for recovery, including across an interrupted upgrade.
    if [ -f compose.yaml ] && ! cmp -s compose.yaml "$release_compose"; then
        cp -p compose.yaml compose.yaml.previous
    fi
    cp "$release_compose" compose.yaml
fi
services="$(docker compose ps --all --format '{{.Service}}')"
server_scale="$(grep -cx server <<< "$services" || true)"
worker_scale="$(grep -cx worker <<< "$services" || true)"
server_scale=$((server_scale > 0 ? server_scale : 1))
worker_scale=$((worker_scale > 0 ? worker_scale : 1))
port="$(setting PROTOMAP_PORT)"
url="http://localhost:${port:-3300}"

# The release that runs already needs no migration, and so no downtime: only the services that are not running start.
if [ "$from" = "$release" ]; then
    rm -f compose.yaml.previous
    if ! step "Starting any stopped services of ProtoMap Self-Hosted ${release}" \
        start_services "$server_scale" "$worker_scale" --remove-orphans; then
        show_server_log
        fail "ProtoMap Self-Hosted did not start." \
            "Fix the error above, then run ${scripts}/upgrade.sh${name_option} again."
    fi
    say "ProtoMap Self-Hosted ${release} is already running at ${url}."
    install_cli
    if [ -n "$pinned" ] && [ "$pinned" != latest ]; then
        say "" "ProtoMap Self-Hosted is at ${release}, which PROTOMAP_VERSION in ${shown}/.env names." \
            "To upgrade to the latest release, remove that line, then run ${scripts}/upgrade.sh${name_option} again."
        exit 0
    fi
    say "" "ProtoMap Self-Hosted is up to date."
    exit 0
fi
if [ -n "$from" ]; then
    say "Upgrading ProtoMap Self-Hosted ${from} to ${release}."
else
    say "Upgrading to ProtoMap Self-Hosted ${release}."
fi

status=0
step "Stopping ProtoMap Self-Hosted and migrating its database" migrate_database || status=$?
if [ "$status" -ne 0 ]; then
    # Each migration runs in a transaction of its own, so a failed one changes nothing, while earlier migrations in the
    # same run stay applied. Additive migrations still let the previous release start again; a contract migration that
    # raised schema_compatibility.min_migration does not. So it is reported as running only once its servers are healthy,
    # which start alone first (see start_services).
    running=()
    # Without a release that runs, no definition is the running one's.
    [ -n "$from" ] || rm -f compose.yaml.previous
    if [ -n "$from" ]; then
        # The release that runs again keeps its own definition, which the next 'docker compose up' reads.
        [ ! -f compose.yaml.previous ] || mv -f compose.yaml.previous compose.yaml
        if docker compose start server > /dev/null 2>&1 && servers_become_healthy; then
            docker compose start > /dev/null 2>&1 || true
            running=("ProtoMap Self-Hosted ${from} is running again.")
            # The pull moved the images' tags, so the next 'docker compose up' would run the new release, which refuses
            # the database, unless .env names the running one.
            if [ "${pinned:-latest}" != "$from" ]; then
                restore="remove that line again"
                [ "${pinned:-latest}" = latest ] || restore="set it back to ${pinned}"
                running+=("To keep it running when Docker Compose next starts it, such as after a change to .env," \
                    "set PROTOMAP_VERSION=${from} in ${shown}/.env, and ${restore} before you" \
                    "run ${scripts}/upgrade.sh${name_option} again.")
            fi
        else
            # It may fail as an earlier migration of this upgrade changed the database, or as the database cannot be
            # reached, whose return lets it start again by itself, so it is left to keep trying, and its log says why.
            show_server_log
            running=("ProtoMap Self-Hosted ${from} did not start again. Its last log lines are above.")
        fi
    fi
    # Exit 3 means the database's schema floor or applied migration checksums do not match this release (for example,
    # upgrading from a pre-0.14 installation or downgrading past a schema compatibility floor).
    if [ "$status" -eq 3 ]; then
        fail "ProtoMap Self-Hosted ${release} cannot use this database's schema." ${running[@]+"${running[@]}"} \
            "Check the server log above for details. If you are moving from a pre-0.14 installation, back up any" \
            "data to keep and start fresh with:" \
            "  ${scripts}/uninstall.sh${name_option}" "  ${scripts}/install.sh${name_option}" \
            "Starting over deletes every organization, account, and scan."
    fi
    fail "Database migration failed." ${running[@]+"${running[@]}"} \
        "Fix the error above, then run ${scripts}/upgrade.sh${name_option} again."
fi

# The database is the new release's now, so the previous release's definition goes.
rm -f compose.yaml.previous
if ! step "Starting ProtoMap Self-Hosted ${release}" \
    start_services "$server_scale" "$worker_scale" --force-recreate --remove-orphans; then
    show_server_log
    # The database may have been migrated past the previous release's schema floor, so it is not restarted.
    fail "ProtoMap Self-Hosted ${release} did not start, and its database is already migrated for it." \
        "Fix the error above, then run ${scripts}/upgrade.sh${name_option} again."
fi
say "ProtoMap Self-Hosted ${release} is now running at ${url}."
install_cli
# On other computers, the CLI updates itself when logged in to an upgraded server, or can be updated manually.
say "" "ProtoMap Self-Hosted is upgraded." "" \
    "On other computers, update the ProtoMap CLI with:" \
    "  protomap update"
