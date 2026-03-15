# server-tools-bootstrap

Install essential CLI tools on fresh Linux servers with a single command. Designed for servers with as little as 1 GB of RAM.

## Quick start

```bash
git clone https://github.com/titere/server-tools-bootstrap.git
cd server-tools-bootstrap
sudo bash install.sh
```

Interactive mode (choose which categories to install):

```bash
sudo bash install.sh --interactive
```

## Supported distributions

| Distribution | Versions |
|---|---|
| Debian | 11+ |
| Ubuntu | 20.04+ |
| Fedora | 38+ |
| CentOS / CentOS Stream | 8+ |
| Rocky Linux | 8+ |
| AlmaLinux | 8+ |
| RHEL | 8+ |

## Tools installed

### Essentials

curl, wget, git, vim, nano, htop, tmux, screen, unzip, tar, jq, tree, rsync, net-tools, DNS utilities, OpenSSH client + server.

### Modern CLI tools

| Tool | Description | Fallback |
|---|---|---|
| [bat](https://github.com/sharkdp/bat) | cat with syntax highlighting | eget |
| [eza](https://github.com/eza-community/eza) | Modern ls replacement | eget |
| [ripgrep](https://github.com/BurntSushi/ripgrep) | Fast grep alternative | eget |
| [fd](https://github.com/sharkdp/fd) | Fast find alternative | eget |
| [dust](https://github.com/bootandy/dust) | Intuitive du replacement | eget |
| [duf](https://github.com/muesli/duf) | Better df alternative | eget |
| [btop](https://github.com/aristocratos/btop) | Resource monitor | eget |
| [delta](https://github.com/dandavison/delta) | Better git diff | eget |
| [fzf](https://github.com/junegunn/fzf) | Fuzzy finder | eget |

### Diagnostic & Network

ncdu, lsof, strace, mtr, tcpdump, iotop, iftop.

### Productivity

| Tool | Description | Fallback |
|---|---|---|
| [tldr](https://github.com/dbrgn/tealdeer) | Simplified man pages | eget |

## eget fallback

Modern and productivity tools are first installed from distro repositories. If a tool is not available in the repos, [eget](https://github.com/zyedidia/eget) downloads the precompiled binary from GitHub Releases to `/usr/local/bin`.

- Only activates when tools are missing from repos
- Downloads only from hardcoded, established GitHub repositories
- Can be disabled with `--no-eget` for environments that restrict external downloads

## CLI options

| Option | Description |
|---|---|
| `-i`, `--interactive` | Interactive mode: choose categories to install |
| `--verbose` | Show detailed output in unattended mode |
| `--no-eget` | Disable eget fallback (distro repos only) |
| `-h`, `--help` | Show help |
| `-v`, `--version` | Show version |

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Invalid arguments |
| 2 | Not running as root |
| 3 | Unsupported distribution |
| 4 | Package manager failure on essential packages |

## Security notes

- Does **not** open ports or start/enable services
- Does **not** modify system configuration files
- All GitHub repos are hardcoded (no dynamic user input)
- eget downloads over HTTPS only
- Idempotent: safe to run multiple times

## License

[MIT](LICENSE)
