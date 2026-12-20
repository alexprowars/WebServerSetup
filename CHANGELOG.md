# Changelog

Changes are grouped by release, newest first. The dates below refer to local builds.

## 0.5.2 — 2026-12-21

- The dashboard and System Doctor now use the connected server exclusively. Template previews and profile validation still work offline.
- The [quick start](README.md) includes screenshots of the services dashboard and site presets.
- Local test scripts, sample profiles and development notes stay outside the release.

## 0.5.1 — 2026-12-21

### Changed

- Select `packages.sury.org/php` with the host's own codename for `PHP_SOURCE=sury` on both Debian and Ubuntu. The [maintainer has frozen the Ubuntu PPA](https://api.launchpad.net/1.0/~ondrej/+archive/ubuntu/php).
- Show the PHP suite and Oracle MySQL channel in offline previews. Verify requested PHP package versions against the selected suite.
- Stop if an enabled `ondrej/php` PPA would conflict with the new source. Leave existing APT files untouched.

### Tests

- Cover both APT entry formats, disabled entries and wrong package sources in offline tests.
- Extend the disposable Oracle MySQL fixture to Ubuntu 24.04 and 26.04. Compare installed packages with the signed indexes and query MySQL through each site's PHP CLI and PDO driver.

## 0.5.0 — 2026-12-20

### Added

- Discover application templates in [templates/sites](templates/sites/README.md). List, validate and preview them with `template list`, `template check` and `template preview ID`.
- Add WebSocket, streaming HTTP, Laravel with Reverb, Laravel with a separate frontend and Bitrix with a separate frontend.
- Choose site upload and memory limits and the collation for a new managed database. Check MySQL durability settings in System Doctor.
- Verified a clean Ubuntu Server 26.04.1 installation with distribution PHP 8.5, Nginx and MariaDB, including repeat apply, site isolation and a test restore.

### Changed

- Profiles store server settings directly and select site templates by filename using `TEMPLATE`. A saved preset can carry PHP settings and a local HTTP port together.
- Unattended APT checks show all required dependency upgrade approvals for a transaction in one resume command. Each approval selects an exact version.
- Moved Bitrix access checks and cache rules out of the common PHP configuration. Missing Bitrix admin scripts use the admin fallback. Upload scripts and build configuration files are blocked.
- Added isolated Nginx tests for custom sites, local HTTPS, PHP limits, application-specific paths, WebSocket frames and incremental server-sent events.

## 0.4.0 — 2026-12-20

### Added

- Choose from eleven application presets in the site wizard or the CLI. Start from an empty profile or extend an existing one in a new directory.
- Save reusable site settings to a `.conf` file. The next site gets its own domain and user and starts in maintenance mode.
- Serve static HTML and local HTTP backends without a PHP pool. New WordPress and OpenCart handlers include application-specific routing.
- Run `sudo ./setup.sh doctor` from a new or managed server. The report lists independent health checks, recommendations and an overall status.
- Added local route tests with isolated Nginx and PHP-FPM processes.
- Included the [MIT license](LICENSE). The copyright holder is pending.

## 0.3.0 — 2026-12-20

- Translated the interface, command search, help, diagnostics, examples, tests and documentation into English.
- Standard confirmations accept `y` and `yes`. Pressing Enter cancels. Sensitive prompts retain their exact confirmation requirements.
- Corrected the display of literal host and database names.

## 0.2.0 — 2026-12-20

- Introduced the keyboard dashboard, searchable command list and five-step setup wizard.
- Added RGB, 256-color and basic color modes, `NO_COLOR`, terminal resizing and a numbered menu fallback.
- Showed the active MySQL channel and explained when a separate migration is required.

## 0.1.0 — 2026-12-20

- First Bash release with profile validation, preview, plan, apply, health checks, interrupted-run recovery and portable export.
- Added Nginx, PHP-FPM, an optional Apache backend, distribution and Surý PHP, MariaDB or Oracle MySQL, and NodeSource LTS selection.
- Included host configuration, site lifecycle commands, PHP extensions, database grants and dumps, and separate operations for TLS, SSH, UFW, Supervisor and mail.
