# Angee on Proxmox VE

A one-command installer that creates a Debian 13 LXC container on a Proxmox VE host and runs an [Angee](https://github.com/ang-ee/angee-django) instance in it. The scripts follow the [community-scripts](https://community-scripts.org) layout and run on their shared engine ([community-scripts/core](https://github.com/community-scripts/core)), so the install wizard, defaults and `update` command work the same way as theirs.

## Install

Run this in the **Proxmox VE host** shell (Datacenter → your node → Shell), as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/ang-ee/angee-proxmox/main/ct/angee.sh)"
```

Pick **Default Install** in the wizard, or **Advanced Install** to change the container ID, resources, network or storage.

The script then:

1. Creates an unprivileged Debian 13 container with nesting and keyctl enabled, which Docker needs.
2. Installs git and Docker CE with the compose and buildx plugins.
3. Installs the `angee` and `angee-operator` binaries from the latest [angee-operator release](https://github.com/ang-ee/angee-operator/releases) and checks them against the release's `SHA256SUMS`.
4. Creates an `angee` user and renders the stack into `/opt/angee` with `angee init -t staging`.
5. Adds an `angee` systemd service that runs `angee up` at boot and `angee down` at shutdown, then starts it.

The first start clones the framework, installs dependencies, generates migrations, provisions the database and builds the web app, so it takes 10–20 minutes. When it finishes, the script prints the URL and the admin login:

```
http://<container-ip>:5173
Login: admin / <generated password>
```

### Defaults and overrides

| Setting | Default | Override |
| --- | --- | --- |
| CPU cores | 4 | `var_cpu=8` |
| RAM | 8192 MiB | `var_ram=16384` |
| Disk | 40 GB | `var_disk=80` |
| OS | Debian 13 | `var_version=12` |
| Angee CLI version | latest release | `var_angee_version=0.28.0` |
| Stack template | `staging` (angee-django `main`) | `var_angee_template=staging@<git-ref>` |

Set overrides as environment variables in front of the command, for example:

```bash
var_cpu=8 var_ram=16384 bash -c "$(curl -fsSL https://raw.githubusercontent.com/ang-ee/angee-proxmox/main/ct/angee.sh)"
```

The engine reads every other `var_*` setting it supports, such as `var_hostname`, `var_net`, `var_brg` and `var_container_storage`. See the [community-scripts docs](https://community-scripts.org/docs) for the full list.

## Requirements

- Proxmox VE 8 or 9 on amd64 or arm64.
- Storage that supports Docker's overlay2 driver: LVM-thin, directory storage, or ZFS 2.2 or later (Proxmox VE 8 and later ship it).
- Outbound HTTPS to github.com, ghcr.io and Docker Hub.

## Using the instance

Commands that drive the stack run as the `angee` user, inside the container:

```bash
pct enter <ctid>                                                      # from the Proxmox host
runuser -u angee -- angee --root /opt/angee status                    # services and jobs
runuser -u angee -- angee --root /opt/angee logs -f                   # follow logs
runuser -u angee -- angee --root /opt/angee secret reveal admin-password
systemctl restart angee                                               # stop and start the whole stack
```

| Path | Contents |
| --- | --- |
| `/opt/angee/angee.yaml` | Stack manifest rendered from the template |
| `/opt/angee/.env` | Generated secrets: Django secret key, database password, admin password, operator token |
| `/opt/angee/data/` | PostgreSQL data, media and the Python environment |
| `/opt/angee/workspaces/src/angee` | The angee-django checkout the instance runs |

## Updating

Run `update` in the container's console. It:

- Installs a newer `angee` CLI if one has been released, again checked against `SHA256SUMS`.
- Syncs the framework checkout to angee-django `main` with `angee ws sync-base src`, when `main` has moved.
- Pulls the latest container images, then restarts the stack. The restart re-runs the setup chain: dependencies, migrations, provisioning and the web build.

## Things to know

- **The data is disposable.** The `staging` template generates its own migration history on the server. An upstream model change that needs a reviewed data migration, or drops a populated table, stops the update at the `makemigrations` job. Use this for evaluation and staging, not for data you need to keep.
- **The stack tracks `main`.** The template, the framework and the `:latest` images all follow angee-django `main`, so an update can bring breaking changes. Pin the template with `var_angee_template=staging@<git-ref>` at install time to stay on a known revision.
- **Access by IP is tied to the IP at install time.** Django only accepts the container's IP and hostname that were current when the stack was rendered. Give the container a static IP or a DHCP reservation. If the IP changes anyway, re-render and restart:

  ```bash
  cd /opt/angee
  runuser -u angee -- angee --root /opt/angee stack update --template --input ingress_aliases=<new-ip>,$(hostname -s)
  systemctl restart angee
  ```

- **Live operator updates need `localhost`.** The operator only accepts WebSocket connections from `http://localhost:5173`, so pages that stream live operator state won't update when the app is opened by IP. Everything else works. For full functionality, tunnel the port and open `http://localhost:5173`:

  ```bash
  ssh -L 5173:127.0.0.1:5173 root@<container-ip>
  ```

- **Ports.** The app is on 5173. The operator API listens on `127.0.0.1:9000` inside the container only. The agent edge proxy is on 8080.
- **Diagnostics.** On first run, the community-scripts engine asks whether to send anonymous install diagnostics. The answer is stored in `/usr/local/community-scripts/diagnostics` on the Proxmox host.

## Developing these scripts

Run from a branch or fork. The engine reads the install script from `COMMUNITY_SCRIPTS_URL`, so set it to the same base you fetch `ct/angee.sh` from:

```bash
COMMUNITY_SCRIPTS_URL=https://raw.githubusercontent.com/ang-ee/angee-proxmox/<branch> \
  bash -c "$(curl -fsSL "$COMMUNITY_SCRIPTS_URL/ct/angee.sh")"
```

Or run from local checkouts on the Proxmox host. Clone this repo and the engine side by side, then run the script directly; nothing is fetched from this repo:

```bash
git clone https://github.com/ang-ee/angee-proxmox.git
git clone https://github.com/community-scripts/core.git
bash angee-proxmox/ct/angee.sh
```

`dev_mode=keep,net` in front of either command keeps a failed container for inspection and logs every URL the engine fetches.

Layout:

```
ct/angee.sh                 # runs on the Proxmox host: container settings and update_script()
install/angee-install.sh    # runs inside the new container: Docker, CLI, stack, service
```

`ct/angee.sh` points `_CS_DEFAULT_URL` at this repository. That is how the one-line install finds `install/angee-install.sh` here, and how the container's `update` command finds `ct/angee.sh` again.

## Credits

Built on the [community-scripts](https://github.com/community-scripts) engine and script conventions (MIT). This project is not affiliated with community-scripts, and the script is not listed on community-scripts.org.
