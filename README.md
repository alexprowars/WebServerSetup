# Server Setup

Configure a web server over SSH with an interactive Bash dashboard. Review changes before applying them and export the profile to repeat the setup on another host.

**Tested on** Debian 13, Ubuntu 24.04 LTS and Ubuntu 26.04 LTS (amd64).

![Services dashboard showing Nginx, Apache, MySQL and two PHP-FPM versions running on Ubuntu](docs/screenshots/dashboard.png)

## Quick start

Start with a fresh server running Bash 5 or later, systemd and APT. Take a snapshot first. Clone or download this repository, then open the dashboard from the project directory.

```bash
sudo ./setup.sh
```

1. Press `N` to start the wizard. Choose PHP versions and extensions, MySQL or MariaDB, and optional tools such as Node.js and Fail2ban.
2. Open **Sites → Add site** and pick one of 16 presets or [add your own template](templates/sites/README.md).
3. Review the plan and confirm the changes. New sites start in maintenance mode so you can deploy your code before enabling them.

Press `/` to search for a command, `Esc` to go back and `Q` to quit.

![Site preset picker with Laravel selected and options for WordPress, Bitrix, Node.js and other applications](docs/screenshots/presets.png)

## Command line

List presets and preview the Nginx and PHP-FPM configuration for a Laravel site offline.

```bash
bash setup.sh preset list
bash setup.sh template preview laravel
```

On a server, run `sudo ./setup.sh doctor` to check services and sites. Use `bash setup.sh --help` for all commands.

[Site templates](templates/sites/README.md) · [Changelog](CHANGELOG.md) · [MIT license](LICENSE)
