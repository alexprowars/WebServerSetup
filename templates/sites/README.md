# Add a site template

Each `.tpl` in this folder becomes a choice in **Sites → Add site** and in the setup wizard. Run the following commands from the toolkit root on the machine where you launch Server Setup.

```bash
cp templates/sites/php-app.tpl templates/sites/myapp.tpl
```

Edit `templates/sites/myapp.tpl`. For example, give the site a health endpoint served by Nginx and send application requests to the front controller.

```nginx
# NAME=My application
# ENGINE=php-app
# ORDER=200
# EXTENSIONS=curl,mbstring,mysql,opcache,xml,zip

location = /health { return 200 "ok\n"; }
@FRONT@
```

Run these commands without root access.

```bash
./setup.sh template list
./setup.sh template check
./setup.sh template preview myapp
./setup.sh preset create myapp app.test --output ./app-profile
./setup.sh validate --profile ./app-profile
```

The preview shows an active sample. A new profile starts in maintenance mode. Reopen the dashboard after editing files. For an existing managed server, use `sudo ./setup.sh site add myapp` or choose **My application** in the picker. Deploy the application before enabling the site.

## File rules

- The filename without `.tpl` is the template ID. Use a lowercase letter first, followed by lowercase letters, digits, hyphens or underscores. Maximum length is 48 characters. `custom` is reserved for loading a saved preset.
- Put a regular text file of up to 64 KiB directly in this folder. Avoid symlinks. The first lines can contain optional `# KEY=value` fields. Each field can appear once.
- Write directives for the inside of a single Nginx `server` block. Server Setup supplies the domain, listeners, logs, certificate paths, ACME location, redirect and maintenance response. A complete virtual host copied from `sites-available` needs to be reduced to the relevant directives.
- Keep this directory under administrator control. Templates are read as text. Their Nginx and Apache directives take effect with server privileges. Review every file before installation. Keep credentials, private keys and per-host access lists separate.
- Run `template check` to validate filenames, metadata, placeholders and rendering. It does not parse Nginx syntax or test an application. Test a new route on a disposable VM. The installer runs `nginx -t` before reloading the service.

| Field | Default and meaning |
|---|---|
| `NAME` | Filename stem. The label appears in the menu beside the ID |
| `ORDER` | `500`. Lower values appear first, with ties sorted by filename. Allowed range is 0–999 |
| `ENGINE` | `php`. Select a runtime and directory layout from the table below |
| `EXTENSIONS` | Suggested PHP packages, comma-separated. The default is `curl,gd,mbstring,mysql,xml,zip` for PHP sites. Use `none` for an empty list |
| `REQUIRED` | Subset of `EXTENSIONS` the operator must keep. Defaults to `none` |
| `PORT` | Required for an HTTP upstream. Use a loopback port between 1024 and 65535, excluding 8080. The site can override it with `UPSTREAM_PORT` |

| Engine | Site layout and resources |
|---|---|
| `php` | `public_html`, a PHP-FPM pool and [common PHP rules](../web.tpl) |
| `php-app` | `app/public` with the same PHP resources. See [Laravel](laravel.tpl) |
| `apache` | `public_html`, an FPM pool and a required [Apache companion](../apache/bitrix-apache.tpl) at `templates/apache/ID.tpl`. Apache listens on `127.0.0.1:8080` |
| `static` | `public_html` with [static file restrictions](../partials/static.tpl). No PHP pool |
| `proxy` | A loopback HTTP service with [dotfile restrictions](../partials/proxy-guards.tpl). No document root or PHP pool |

A PHP or PHP application template can also have one local HTTP upstream. See [Laravel with Reverb](laravel-reverb.tpl), [Laravel with a separate frontend](laravel-frontend.tpl) and [Bitrix with a separate frontend](bitrix-frontend.tpl). Adjust the route prefixes in your copy to match the application.

## Placeholders

The renderer substitutes these literal markers. Nginx variables such as `$uri`, `$host` and `$query_string` stay intact.

| Marker | Expansion |
|---|---|
| `@DOMAIN@`, `@NAMES@` | Primary name and space-separated names including aliases |
| `@BASE@`, `@USER@` | Site directory and Linux account |
| `@ROOT@`, `@SOCKET@` | Document root for file-based sites and FPM socket for PHP sites |
| `@FRONT@` | Catch-all front controller including `@INDEX@` |
| `@INDEX@` | Exact `/index.php` FPM handler and a denial for other PHP requests |
| `@ASSETS@` | Serve existing files with selected extensions under `/build/assets/` for 30 days |
| `@BITRIX@` | [Bitrix access and cache rules](../partials/bitrix.tpl) |
| `@BITRIX_FPM@` | Bitrix rules, PHP handling and named rewrite targets. Add the desired `location /` separately |
| `@PORT@` | Local upstream port, supplied by the template or overridden by the site |
| `@PROXY@` | A complete `location /` for a local HTTP backend |
| `@PROXY_HEADERS@` | Forwarding headers for a custom proxy location |
| `@WEBSOCKET@` | Proxy directives inside a location, including HTTP upgrade headers. An active site using this marker requests the shared connection map |
| `@SERVER_ALIAS@` | Optional Apache `ServerAlias` line in the companion file |

Use one catch-all location. Keep restrictive expressions ahead of broader expressions in [Nginx location matching](https://nginx.org/en/docs/http/ngx_http_core_module.html#location). Shared snippets live in [partials](../partials). To add a template, use a listed snippet or write literal directives in your template. The renderer does not resolve arbitrary include paths.

## Profiles and presets

`TEMPLATE=myapp` in `sites/app.test.conf` selects `myapp.tpl`. A saved `.conf` preset carries reusable settings such as the PHP branch, extensions, limits and upstream port. It references the template by ID. Copy the reviewed template and any companion alongside the toolkit on every destination. Run `template check` and validate the exported profile there. Editing a shared template affects every site selecting it on the next apply. To isolate changes, create a separate ID for new sites.
