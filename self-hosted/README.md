# ProtoMap Self-Hosted

Run ProtoMap in your own environment with the `hounddogai/protomap-self-hosted` Docker image. The scripts in
`self-hosted/scripts` run from any folder. Each installation keeps its `compose.yaml`, its settings, and its backups in
`~/.protomap/self-hosted/<name>` (`~/.protomap/self-hosted/protomap` by default), so the scripts in any clone can find
it. Run them as the user who installed it.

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

The installer asks for the installation type and the server's port, 3300 by default:

1. **Trial:** The quickest way to try ProtoMap. PostgreSQL is set up locally for you.
2. **Production:** Use a dedicated PostgreSQL 18 cluster. Supply the database owner's URL and give the owner
   `CREATEROLE`. Only the migration service uses that account. It creates separate logins for the API and worker,
   which PostgreSQL restricts to one organization at a time.

To install without questions, such as from a script, give your choices as options:

```shell
./self-hosted/scripts/install.sh --trial --port=3300
PROTOMAP_DATABASE_URL='postgres://USER:PASSWORD@HOST:PORT/DATABASE' ./self-hosted/scripts/install.sh --production
```

`./self-hosted/scripts/install.sh --help` lists every option, such as `--dashboard-port` for the job queue dashboard
(8801 on `127.0.0.1` by default). Each installation on a computer needs its own Docker Compose project name, `protomap`
by default, so give a second installation a different one with `--name`, such as `--name=protomap-2`. The upgrade and
uninstall scripts then take the same `--name`.

When the installation finishes:

1. Open the ProtoMap URL the installer prints, such as `http://localhost:3300`, or this computer's address from another
   computer.
2. Enter the one-time setup key, which the installer prints when it runs in a terminal, and keeps as
   `PROTOMAP_SETUP_KEY` in `~/.protomap/self-hosted/protomap/.env`.
3. Create your organization and owner account.

The installer also installs the latest ProtoMap CLI, which updates itself. In Trial mode, it logs the CLI in as the
owner, so you can scan a repository right away:

```shell
protomap scan /path/to/repository
```

When the CLI is already logged in to another server, such as ProtoMap's cloud, the installer asks before it replaces
that login, and backs it up so uninstalling can restore it. When the installer cannot ask, such as in a script, it
leaves the CLI's login alone unless you pass `--replace-login`; log in to this server later with
`protomap login --server=<address>`. Each scan prints its **Destination** before it starts.

To install the CLI on other computers, choose what scans read with `.protomapignore`, and connect coding agents, see
the [main README](../README.md).

## Configuration

The installer writes your settings to `~/.protomap/self-hosted/protomap/.env`, and
[`self-hosted/.env.example`](.env.example) explains every setting. After you change them, apply them with
`docker compose --file ~/.protomap/self-hosted/protomap/compose.yaml up -d`. Each upgrade replaces that `compose.yaml`
with the clone's, so make changes in `.env`.

Back up `.env` along with your database. Its `PROTOMAP_SECRET_KEY` encrypts the secrets that ProtoMap Self-Hosted
stores: AI provider API keys, the SMTP password, and single sign-on client secrets. If the key changes, ProtoMap
Self-Hosted keeps running but can no longer read them, so Settings asks for each one again, and single sign-on logins
under way fail.

By default, ProtoMap Self-Hosted is reachable from other machines on your network over plain HTTP. For anything but a
trial, put a proxy that serves HTTPS in front of it, and set `PROTOMAP_BIND_ADDRESS=127.0.0.1` so that only the proxy
can reach it. ProtoMap Self-Hosted leaves `Strict-Transport-Security` to that proxy, so have it send the header once
the server is reached only over HTTPS. To count failed logins and other limits per client, also set
`PROTOMAP_CLIENT_ADDRESS_HEADER` to the header in which the proxy passes on each client's address (see
[`self-hosted/.env.example`](.env.example)).

## Upgrade

Back up your database and `.env` first. ProtoMap Self-Hosted is briefly unavailable during the upgrade.

When upgrading from `0.14.0` or `0.15.0`, the script adds the database host and path and generates separate API and
worker passwords in `.env`. If you use external PostgreSQL, make sure the installation has a dedicated cluster and
the account in `PROTOMAP_DATABASE_URL` owns the database and has `CREATEROLE`. After the migration, going back to the
previous release requires restoring the backup.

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

ProtoMap Self-Hosted runs the latest `hounddogai/protomap-self-hosted` release unless `PROTOMAP_VERSION` in its `.env`
names another, such as `1.2.3`. If a database migration fails, the script tries to restart the previous release, which
succeeds unless an earlier migration in the same run raised the database's schema compatibility floor. If the previous
release cannot start again, or the new release fails to start after its migrations, the server stays stopped while you
investigate. Either way, fix the reported error and run the upgrade again, which goes on from where it stopped. The
upgrade also installs the latest CLI.

Upgrades from `0.14.0` onward preserve existing scans without requiring a full rescan. Installations from releases
before `0.14.0` must start fresh with `uninstall.sh` and `install.sh`. On other computers, a CLI that updates itself
holds back until the server supports any newer format, then updates automatically. To update one now, run
`protomap update`. On ephemeral CI runners that install the CLI fresh on every job, pass `--version=<server-version>`
to the installer (or pin the `hounddogai/protomap` image tag) if your server does not upgrade on the same schedule.

The upgrade refuses a release older than the one running. To go back to one, first set `PROTOMAP_VERSION` in `.env` to
that release, then restore the database backup made before upgrading from it into an empty database, as below: its last
command starts that release. Started before `PROTOMAP_VERSION` names it, the newer release would migrate the backup
again.

## Uninstall

Uninstall removes ProtoMap Self-Hosted and its data. It offers to back up `.env`, the CLI's login, and the bundled
database first, into the installation's folder. It keeps the CLI, those backups, the clone, and your own PostgreSQL
database. If a Trial installation replaced the CLI's login, uninstalling restores it.

```shell
./self-hosted/scripts/uninstall.sh
```

To start over, uninstall, then run `./self-hosted/scripts/install.sh` again. With your own PostgreSQL, use a new or
empty database.

To restore a database backup, such as `~/.protomap/self-hosted/protomap/protomap-backup.20260101-120000.sql` that
uninstalling made, into a fresh Trial installation of the same name: stop the services that use the database, empty it,
since a newer release may have added tables the backup does not drop, load the backup, set `PROTOMAP_SECRET_KEY` in
`.env` to the one in the matching `.env.backup.20260101-120000`, start the services, and log the CLI in again with
`protomap login --server=<address>`:

```shell
cd ~/.protomap/self-hosted/protomap
docker compose stop proxy worker server
docker compose exec -T postgres sh -c \
  'dropdb --username="$POSTGRES_USER" "$POSTGRES_DB" && createdb --username="$POSTGRES_USER" "$POSTGRES_DB"'
docker compose exec -T postgres \
  psql --set ON_ERROR_STOP=1 --quiet --username=protomap protomap < protomap-backup.20260101-120000.sql
docker compose up --detach --wait
```
