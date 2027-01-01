# ProtoMap Self-Hosted

Run ProtoMap in your own environment with the `hounddogai/protomap-self-hosted` Docker image. The scripts in
`self-hosted/scripts` can be run from any directory. Each installation stores its `compose.yaml`, `.env` settings, and
backups in `~/.protomap/self-hosted/<name>` (`~/.protomap/self-hosted/protomap` by default), so scripts from any clone
can find it. Always run these scripts as the user who created the installation.

![The services of a scanned repository, and how they call each other](images/service-sphere.png)

## Requirements

- Docker with Compose 2.23.1 or newer
- At least 4 GB of RAM and 20 GB of disk space

## Installation

```shell
git clone https://github.com/hounddogai/protomap.git
cd protomap
./self-hosted/scripts/install.sh
```

The installer prompts for the installation type and server port (3300 by default):

1. **Trial:** The quickest way to try ProtoMap. PostgreSQL is set up locally for you.
2. **Production:** Use a dedicated PostgreSQL 18 cluster. Supply the database owner's URL and grant the owner
   `CREATEROLE`. Only the migration service uses that account. It creates separate logins for the API and worker,
   which use PostgreSQL Row-Level Security to isolate each organization's data.

For non-interactive installation (such as from a script), pass your choices as flags:

```shell
./self-hosted/scripts/install.sh --trial --port=3300
PROTOMAP_DATABASE_URL='postgres://USER:PASSWORD@HOST:PORT/DATABASE' ./self-hosted/scripts/install.sh --production
```

`./self-hosted/scripts/install.sh --help` lists every option, such as `--dashboard-port` for the job queue dashboard
(8801 on `127.0.0.1` by default). Each installation on the same host requires a unique Docker Compose project name
(`protomap` by default). Pass `--name` (for example, `--name=protomap-2`) for additional installations, and pass the
same `--name` flag to the upgrade and uninstall scripts.

When the installation finishes:

1. Open the ProtoMap URL printed by the installer (such as `http://localhost:3300`, or the host's network address from
   another machine).
2. Enter the one-time setup key printed in your terminal (also saved as `PROTOMAP_SETUP_KEY` in
   `~/.protomap/self-hosted/protomap/.env`).
3. Create your organization and Owner account.

The installer also installs the latest ProtoMap CLI, which updates itself automatically. In Trial mode, it logs the CLI
in as the Owner so you can scan a repository right away:

```shell
protomap scan /path/to/repository
```

If the CLI is already logged in to another server (such as ProtoMap Cloud), the installer asks before replacing that
login and backs it up so uninstalling can restore it. In non-interactive mode (such as in a script), it keeps the
existing login unless you pass `--replace-login`; you can log in to this server later with
`protomap login --server=<URL>`. Each scan prints its **Destination** before it starts.

To install the CLI on other machines, configure ignored files with `.protomapignore`, and connect coding agents, see
the [main README](../README.md).

## Configuration

The installer writes your settings to `~/.protomap/self-hosted/protomap/.env`, and
[`self-hosted/.env.example`](.env.example) explains every setting. After you change them, apply them with
`docker compose --file ~/.protomap/self-hosted/protomap/compose.yaml up -d`. Each upgrade overwrites `compose.yaml`
from your repository clone, so keep all customizations in `.env`.

Back up `.env` along with your database. Its `PROTOMAP_SECRET_KEY` encrypts the secrets that ProtoMap Self-Hosted
stores: AI provider API keys, the SMTP password, and single sign-on client secrets. If the key changes, ProtoMap
Self-Hosted keeps running, but stored secrets will become unreadable: you will need to re-enter them in Settings, and
any in-progress SSO logins will fail.

By default, ProtoMap Self-Hosted is reachable from other machines on your network over plain HTTP. For anything other
than a trial, place an HTTPS reverse proxy in front of it, and set `PROTOMAP_BIND_ADDRESS=127.0.0.1` so that only the
proxy can reach it. ProtoMap Self-Hosted leaves `Strict-Transport-Security` to that proxy, so configure it to send the
header once the server is reached only over HTTPS. To enforce per-client rate limits (such as failed login attempts),
also set `PROTOMAP_CLIENT_ADDRESS_HEADER` to the header in which the proxy forwards each client's IP address (see
[`self-hosted/.env.example`](.env.example)).

## Upgrade

Back up your database and `.env` first. ProtoMap Self-Hosted is briefly unavailable during the upgrade.

To back up the bundled database of an installation named `protomap`:

```shell
cd ~/.protomap/self-hosted/protomap
docker compose exec -T postgres sh -c 'pg_dump --clean --if-exists --username="$POSTGRES_USER" "$POSTGRES_DB"' \
  > "protomap-backup.$(date +%Y%m%d-%H%M%S).sql"
```

Then upgrade from your clone:

```shell
git pull && ./self-hosted/scripts/upgrade.sh
```

ProtoMap Self-Hosted runs the latest `hounddogai/protomap-self-hosted` release unless `PROTOMAP_VERSION` in `.env`
specifies a different version (such as `1.2.3`). If a database migration fails, the script tries to restart the
previous release, which succeeds unless an earlier migration in the same run raised the database's schema compatibility
floor. If the previous release cannot start again, or the new release fails to start after its migrations, the server
stays stopped while you investigate. Either way, fix the reported error and re-run the upgrade script to resume from
where it stopped. The upgrade also installs the latest CLI.

Upgrades from `0.17.0` onward preserve existing scans without requiring a full rescan. Installations that run `0.16.0`
or earlier cannot be upgraded and must start fresh with `uninstall.sh` and `install.sh`. On other computers, a CLI with
automatic updates enabled holds back until the server supports any newer format, then updates automatically. To update
one immediately, run `protomap update`. On ephemeral CI runners that install the CLI fresh on every job, pass
`--version=<server-version>` to the installer (or pin the `hounddogai/protomap` image tag) if your server does not
upgrade on the same schedule.

The upgrade script will not downgrade to an older release. To roll back to an earlier version, first set
`PROTOMAP_VERSION` in `.env` to that version, then restore your pre-upgrade database backup into an empty database
using the commands below (the final command starts the older release). Make sure `PROTOMAP_VERSION` is set before
starting the containers, or the newer release will re-migrate the restored backup.

## Uninstall

Uninstall removes ProtoMap Self-Hosted and its data. Before removing anything, the script offers to back up `.env`, the
CLI login, and the bundled database into the installation directory. It keeps the CLI, those backups, the clone, and
your own PostgreSQL database. If a Trial installation replaced the CLI's login, uninstalling restores it.

```shell
./self-hosted/scripts/uninstall.sh
```

To start over, uninstall, then run `./self-hosted/scripts/install.sh` again. With your own PostgreSQL, use a new or
empty database.

To restore a database backup created during uninstall (for example,
`~/.protomap/self-hosted/protomap/protomap-backup.20260101-120000.sql`) into a fresh Trial installation of the same
name, stop the application services, recreate the empty database (to drop any tables added by newer releases), load the
SQL dump, copy `PROTOMAP_SECRET_KEY` from the matching `.env.backup.20260101-120000` into `.env`, start the services,
and log the CLI in again with `protomap login --server=<URL>`:

```shell
cd ~/.protomap/self-hosted/protomap
docker compose stop proxy worker server
docker compose exec -T postgres sh -c \
  'dropdb --username="$POSTGRES_USER" "$POSTGRES_DB" && createdb --username="$POSTGRES_USER" "$POSTGRES_DB"'
docker compose exec -T postgres \
  psql --set ON_ERROR_STOP=1 --quiet --username=protomap protomap < protomap-backup.20260101-120000.sql
docker compose up --detach --wait
```
