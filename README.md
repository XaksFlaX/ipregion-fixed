# ipregion-fixed

**English** | [Русский](README.ru.md)

A bash script for determining your IP geolocation using various GeoIP services and popular websites.  
This is a fork of [Davoyan/ipregion](https://github.com/Davoyan/ipregion) (itself a fork of the [original script](https://github.com/vernette/ipregion/))
that fixes proxy leaks and unattended package installs, adds availability checks for ChatGPT, Claude, Gemini, Copilot,
Grok and Netflix, brings back the Disney+ check of the original script, shows whether the IP is flagged as hosting or VPN
and which DNS resolver it uses, ends with a short summary and runs the checks in parallel. Details below.

## Usage
The latest [release](https://github.com/XaksFlaX/ipregion-fixed/releases):
```bash
bash <(curl -fsSL https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh)
```
Safer: download the release, check its SHA-256, read it, then run it as a regular user:
```bash
curl -fsSLO https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh
curl -fsSLO https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh.sha256
sha256sum -c ipregion.sh.sha256
less ipregion.sh
bash ipregion.sh
```
The development version from `main` (changes that are not released yet):
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/XaksFlaX/ipregion-fixed/main/ipregion.sh)
```

### Output example

A VPS in Moldova, version 2026.12.01.5 (IP addresses and ASN are hidden):

![Example output of ipregion-fixed](docs/example-output.png)

How to read it:

- **Blocks** — Google and YouTube, AI assistants, Video, Music, Social, Closed to Russia, Other,
  then GeoIP databases, CDN and IP reputation.
- **Columns** — the same check over IPv4 and IPv6. `N/A` in the IPv6 column usually means the service has no IPv6.
  ip-api.com and ipquery.io have no IPv6 either, but they look up any address: they are asked about the IPv6 address over IPv4
  (not ipapi.is: its free tier allows 30 requests a day per IP and then blocks the IP for a day).
- **Country codes** — where the service thinks the IP is. Here services disagree: about half see Moldova (`MD`), half Romania (`RO`).
- **YouTube Premium / Music `No`** — Google sees Moldova, where they are not offered.
- **ChatGPT / Claude / Gemini / Copilot Access `Yes`** — all four work from this IP; ChatGPT, Gemini and Copilot themselves
  see Moldova.
- **Netflix Catalog `Originals only`** — Netflix shows only its own titles here.
- **Disney+ `No`** — Disney refuses this IP ("Forbidden location").
- **Reddit `Blocked`** — Reddit blocks this IP (typical for hosting); Guest Access `No`: even the site does not open.
- **The second block** — GeoIP databases; **CDN** — the country and airport code of the node that serves video.
  ipapi.is is `N/A` here: it had blocked this IP for a day after 30 requests (see [A reason instead of N/A](#a-reason-instead-of-na)).
- **[Network block](#ip-reputation-and-dns)** — all three sources see a hosting address, proxycheck also calls it a VPN;
  the DNS resolver is Google in Germany (checked once, so the IPv6 column says `same as IPv4`).
- **Legend** — share of services that see each country, counted over country codes only.
- **[Summary](#summary)** — what works and what does not, per IP version. Here two kinds of refusals are visible:
  YouTube Premium and Music because of the country (Google sees Moldova), Netflix, Disney+ and Reddit because of the
  hosting/VPN address. On IPv6 Prime Video, Reddit, Swagger, Redis and Dell are `Not checked`: they have no IPv6.

## What is new in this fork

### Availability checks

| Row | Values | How it is decided |
|---|---|---|
| ChatGPT Access | `Yes` / `No` | `api.openai.com` answers `403 unsupported_country_region_territory` where ChatGPT is not offered |
| Claude Access | `Yes` / `No` | without a key the Anthropic API answers `401` in supported regions and `403 Request not allowed` elsewhere |
| Netflix Catalog | `Full` / `Originals only` | two licensed titles are opened; if both are missing while a control title opens, Netflix shows only its own titles (region or proxy detection) |
| Disney+ | country / `No` | Disney+ device registration reports whether the location is supported and which country it sees; `No` also when Disney refuses this IP with "Forbidden location" (seen for hosting IPs even in countries where Disney+ works) |
| Gemini Access | `Yes` / `No` | the country Gemini sees (read from the same page as the `Gemini` row, requested again; the one Google sees if Gemini gives none), looked up in Google's [list of regions where the Gemini API is available](https://aistudio.google.com/docs/available-regions) (downloaded on each run) |
| Copilot Access | `Yes` / `No` | `copilot.microsoft.com` is behind Cloudflare, which answers `error code: 1009` (country banned) where Copilot is not offered; elsewhere it redirects to `copilot.com` |
| Grok Access | `Yes` / `No` | without a key the xAI API answers `401` where Grok works and `403` "This service is not available in your region." elsewhere |

The `Gemini` and `Copilot` rows show the country the service itself sees. Gemini: the page data of `gemini.google.com`
carries it as an ISO alpha-3 code (`DEU`), turned into `DE` with a built-in table from Unicode CLDR (the pattern is the one
oneclickvirt/UnlockTests and lmc999/RegionRestrictionCheck look for). Copilot: the region
`copilot.microsoft.com/c/api/user` reports to an anonymous visitor (`regionCode`); where Copilot is banned the row is `Blocked`.

Disney+ and Gemini Access come from the [original script](https://github.com/vernette/ipregion/) (both were dropped in Davoyan's fork):
Disney+ uses the same request, Gemini the same idea (Google's region list, names compared word by word) without the extra
downloads of CLDR names. Also from the original: two more GeoIP databases (ip2location.io, ifconfig.co),
`Cloudflare CDN` (the Cloudflare data center that serves the IP, e.g. `DE (FRA)`; when `speed.cloudflare.com/meta` has no
data center for the address, the airport code comes from `/cdn-cgi/trace`) and `Microsoft (account)`
(the country login.live.com sees; the Bing row uses it only as the last fallback). Perplexity is not checked: its API answers the same from Russia and from the Netherlands,
and its site is behind bot protection, so there is no regional signal.

### Closed to Russia

Services that close themselves to Russia (from the geoblock list of [vernette/censorcheck](https://github.com/vernette/censorcheck)):
Patreon, Snyk, Swagger, Graylog, Redis, Notion and Dell. Each was checked from Russia, the Netherlands and Germany and kept only
if Russia gets HTTP 403 while the others do not. `Yes` = the site opens, `Blocked` = 403 for this IP, `Captcha` = Cloudflare's
bot check ("Just a moment...") instead of an answer; a 403 is asked up to three times before it counts (one Cloudflare node
can refuse a request that the next one lets through). A server abroad can get
`Blocked` too when some databases place its IP in Russia: on our Aeza server in the Netherlands Patreon answers 403.

### IP reputation and DNS

Most refusals (Reddit, Disney+, Netflix showing only its own titles) are not about the country but about the IP being
a hosting or VPN address. A block after the CDN rows shows how the IP is seen:

| Row | Values | Source |
|---|---|---|
| Network (ipinfo) | `Hosting` / `ISP` / `Business` / `Education`, then `VPN`, `Proxy`, `Tor`, `Relay` if flagged, e.g. `Hosting, VPN` | ipinfo.io: the same free widget answer as the ipinfo.io row, requested once per IP version and over that version (`v6.ipinfo.io` for IPv6): ipinfo answers freely only about the address a request comes from, lookups of other addresses have a small daily quota |
| Hosting (ip-api) | `Yes` / `No` | ip-api.com |
| VPN/Proxy (proxycheck) | `No` / `VPN` / `Proxy` / … | proxycheck.io (free: 100 queries a day per IP) |
| Risk (Scamalytics) | `0, Low` … `100, Very High` | the fraud score from Scamalytics' public page (no key, no relay); many services use such scores to decide on a captcha. In the summary only a risk above Low counts as a flag |
| DNS resolver | country and provider, e.g. `DE Google` | edns.ip-api.com: which resolver looked up a random name. The script's own DoH is bypassed here, so this is the system resolver (or the proxy's one with `-p`). Checked once: the IPv6 column says `same as IPv4` (edns.ip-api.com has no IPv6, so with `-6` it is `N/A`) |

### Summary

After the legend the script prints a short verdict for each IP version:

```text
Summary (IPv4)
Works           Google Search, ChatGPT, Claude, Gemini, Copilot, Grok, Prime Video, Spotify, Patreon, Snyk, Swagger, Graylog, Redis, Notion, Dell
Not available   YouTube Premium, YouTube Music, Netflix (Originals only), Disney+, Reddit
IP flagged as   Hosting (ipinfo), Hosting (ip-api), VPN (proxycheck)
```

`Not checked` lists the services that gave no answer (N/A, Timeout, RateLimited).

### A reason instead of `N/A`

When a check gets no answer, the row shows why:

- `Blocked` — the service answered HTTP 403 (for Reddit: its "blocked by network security" page, typical for datacenter IPs);
- `RateLimited` — HTTP 429, too many requests from this IP;
- `Timeout` — no answer in time;
- `N/A` — anything else: an error page, a changed API, a host that refuses the connection (ipapi.is, for one, blocks
  an IP for a day after 30 requests) or has no address of this IP version.

Rows that answer `Yes` / `No` (Reddit Guest Access, Spotify Signup, YouTube Premium and Music, Netflix Catalog,
Google Search Captcha) say so only when the service really answered: an error page, a timeout or a failed connection
leaves the cell empty with its reason (before 2026.12.01.5 some of them showed `Yes` or `No` then). Google Search Captcha
is `Yes` when Google sends the IP to its `/sorry/` captcha page or answers 429.

### Faster

Checks run 6 at a time (`-P N` to change, `-P 1` for one by one). On our servers a full run takes 12–19 s instead of
22–47 s one by one, with the same results.

The version is printed in the header and in JSON (`script_version`).

### CDN rows are back in the table

`YouTube CDN` and `Netflix CDN` were checked on every run but hidden. Now they are printed after the GeoIP services.
They show the country of the video node that serves this IP and, like `Cloudflare CDN`, the airport code of the node,
e.g. `DE (FRA)` (useful to see how far the server is from it), so they are not counted in the legend.
YouTube node names are parsed for Google's own nodes, ISP nodes and Google Global Cache (the last pattern is from vernette/ipregion).

## What is fixed

Compared to [Davoyan/ipregion@a85abbf](https://github.com/Davoyan/ipregion/blob/a85abbf739e07b1162bee066d756be1e4b9bfcc0/ipregion.sh):

- **SOCKS5 proxy no longer leaks.** Every request goes through one helper, so `-p` and `-i` apply everywhere
  (before, the DoH check, Spotify Signup, Bing, Steam, PlayStation, Amazon Prime, Google Play and restcountries.com bypassed them).
  The proxy is used as `socks5h://`, so DNS is resolved by the proxy as well; DoH is skipped when a proxy is set.
- **No unattended package installs.** Without a terminal (`ssh host 'bash -s'`, cron) the old script skipped the
  "install?" prompt and ran `apt install -y` as root. Now it stops and prints the command to run by hand.
  In a terminal it shows the exact install command first and asks (the default answer is no).
- **Safer installs:** no `NEEDRESTART_MODE=a` (services are not restarted silently), `column` comes from
  `bsdextrautils`/`bsdmainutils` instead of reinstalling `util-linux`, and `pacman -S --needed` instead of a partial `-Syy` upgrade.
- **External IP is confirmed by two different services** (`ifconfig.me` was listed twice; the second one is now `icanhazip.com`).
- **Fixed lookups:** Amazon Prime blocking detection, 2ip.io request, ipapi.is (the API now returns only the country name),
  Bing market codes such as `XL` and `WW` (then the country Bing itself gives the IP, `RevIpCC` in the page, or the country
  of the search market Bing picked, e.g. `es-pa` → `PA`; login.live.com only if the page has neither), YouTube CDN node names like `tzfraa-cd`; an unknown airport code no longer shows `null`;
  the last fallback of the Google row (the country name on Google Play) is matched locally, since restcountries.com closed its v3.1 API
  (Google's spellings such as `South Korea`, `Czechia` or `Bosnia &amp; Herzegovina` are understood too).
- **Reddit shows `Blocked`** instead of an empty value when Reddit answers with its block page. From residential IPs it shows the country.
- **ipapi.co is excluded:** it answers `429 RateLimited` to datacenter IPs.
- The legend counts only country codes, so `Yes`, `No`, `Blocked` and similar values never appear as "countries".
- The temporary files are removed in every mode; dead code is gone.
- GitHub Actions run [ShellCheck](https://www.shellcheck.net/) on every push and pull request that changes `ipregion.sh` and
  check that `SCRIPT_VERSION` has the `YYYY.MM.DD.N` format and grows; a release tag must match it.

## What Davoyan's fork added

Compared to the original script, [Davoyan/ipregion](https://github.com/Davoyan/ipregion) includes several improvements and fixes:

- **Improved IPv6 detection** — previously unreliable in some cases.  
- **Fixed freezes** on certain services.  
- **Adjusted output table alignment** for better readability.  
- **Separated YouTube and Google checks** — sometimes show different regions.  
- **Correct detection of Google China (CN) region**.  
- **Added support for additional services**: 2ip.io, Youtube Music, Bing, and Amazon Prime.  
- **ASN detection using MaxMind database** — same as [IPQuality](https://github.com/xykt/IPQuality/).  
- **CDN services removed from the default group** — can be checked separately if needed.  
- **Enhanced human-readable output** with country name decoding and percentage calculations.  
- **Country names + percentage stats**: alongside ISO codes, shows country names and percentage distribution across services
- **Fixed minor bugs**, e.g., inability to interrupt the script during execution.

The list above is quoted from Davoyan's README. In this fork the CDN rows are shown in the full table again (see above),
and the ASN comes from ipinfo.io instead of the IPQuality author's server (see [Privacy](#privacy)).

## Main features

- Checks your IP geolocation using multiple public GeoIP APIs
- Results from both "primary" GeoIP services and popular web services (YouTube, Netflix, Twitch, etc.)
- Supports both IPv4 and IPv6 (can test separately)
- SOCKS5 proxy and custom network interface support
- JSON output for automation and integration
- Color-coded, easy-to-read table output

## Dependencies

- bash 4 or newer (with 4.3 or newer the checks run in parallel)
- curl
- jq
- `column`: util-linux, or bsdextrautils / bsdmainutils on Debian and Ubuntu
- GNU grep (`grep -P`), sed and coreutils (`timeout`), as on any Linux
- `ip` (iproute2), optional: without it IPv6 support is judged by the address lookups

If something is missing, the script shows the exact install command and asks before running it.

## Country codes

The script outputs country codes in ISO 3166-1 alpha-2 format (e.g., RU, US, DE).  
In the **human-readable output**, the script also shows the **full country name** and **percentage distribution**.  

For manual lookup of codes, you can use the official ISO website: [https://www.iso.org/obp/ui/#search/code/](https://www.iso.org/obp/ui/#search/code/)

## Common use cases

```bash
# Options also work when running straight from GitHub
bash <(curl -fsSL https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh) --group primary

# Show help message
bash ipregion.sh --help

# Check all services with default settings
bash ipregion.sh

# Check only GeoIP services
bash ipregion.sh --group primary

# Check only CDN services
bash ipregion.sh --group cdn

# Check only hosting/VPN flags and the DNS resolver
bash ipregion.sh --group network

# Check only popular web services
bash ipregion.sh --group custom

# Test only IPv4
bash ipregion.sh --ipv4

# Test only IPv6
bash ipregion.sh --ipv6

# Use SOCKS5 proxy
bash ipregion.sh --proxy 127.0.0.1:1080

# Use a specific network interface
bash ipregion.sh --interface eth1

# Set custom curl request timeout in seconds
bash ipregion.sh --timeout 20

# Check services one by one instead of 6 at a time
bash ipregion.sh --parallel 1

# Output result as JSON
bash ipregion.sh --json

# Enable verbose logging
bash ipregion.sh --verbose
```

All options available in the help message (`-h, --help`) can be used and combined.

## Options

```
Usage: ipregion.sh [OPTIONS]

IPRegion — determines your IP geolocation using various GeoIP services and popular websites

Options:
  -h, --help           Show this help message and exit
  -v, --verbose        Enable verbose logging
  -j, --json           Output results in JSON format
  -g, --group GROUP    Run only one group: 'primary', 'custom', 'cdn', 'network', or 'all' (default: all)
  -t, --timeout SEC    Set curl request timeout in seconds (default: 6)
  -4, --ipv4           Test only IPv4
  -6, --ipv6           Test only IPv6
  -p, --proxy ADDR     Use SOCKS5 proxy (format: host:port)
  -i, --interface IF   Use specified network interface (e.g. eth1)
  -P, --parallel N     Check N services at a time (default: 6, 1 = one by one)
      --no-update-check  Do not check GitHub for a newer version of this script

Examples:
  ipregion.sh                     # Check all services with default settings
  ipregion.sh -g primary          # Check only GeoIP services
  ipregion.sh -g custom           # Check only popular websites
  ipregion.sh -g cdn              # Check only CDN endpoints
  ipregion.sh -g network          # Check only hosting/VPN flags and the DNS resolver
  ipregion.sh -4                  # Test only IPv4
  ipregion.sh -6                  # Test only IPv6
  ipregion.sh -p 127.0.0.1:1080   # Use SOCKS5 proxy
  ipregion.sh -i eth1             # Use network interface eth1
  ipregion.sh -j                  # Output result as JSON
  ipregion.sh -v                  # Enable verbose logging
  ipregion.sh -P 1                # Check services one by one
```

### Exit codes

- `0` — done, even if some services gave no answer;
- `1` — an invalid option, no external IP address (no network, a dead proxy or interface), no temporary directory,
  bash older than 4, or missing dependencies that were not installed;
- `130` / `143` / `129` — interrupted with Ctrl-C / SIGTERM / a closed terminal (all background checks are stopped too).

## Privacy

Every check is a request to someone else's service, so these services see the server's IP address (most requests carry a
browser User-Agent, the others curl's own). Nothing else is sent: no host name, files or settings, no results, no run counters, no uploaded reports.

Who sees the IP during a run:

- the services being checked (Google, Netflix, ChatGPT, Reddit…) — that is the point of the check;
- GeoIP and reputation databases (MaxMind, ipinfo, ip-api, proxycheck, Scamalytics…) — they get the address in the request;
  ip-api.com, ipquery.io, proxycheck.io and scamalytics.com get the IPv6 address in a request sent over IPv4 (the first two
  have no IPv6, the reputation rows go over IPv4 whenever there is an IPv4 address) and can link the two addresses of the server;
- helpers: ident.me, ifconfig.me, ipify and icanhazip (external IP), edns.ip-api.com (DNS resolver),
  GitHub (update check, `--no-update-check` turns it off);
- the DNS-over-HTTPS resolver: names are resolved via Cloudflare `1.1.1.1` (Quad9, OpenDNS or AdGuard if it is
  unreachable, the system resolver if none of them answers), which sees the names the script looks up; with `-p` the proxy resolves them instead;
- air-port-codes.com gets an airport code (and sees the server's IPv4 address, like every service).

The ASN used to be looked up at ipinfo.check.place (the IPQuality author's server) with geoip.oxl.app as a fallback;
now it is taken from the ipinfo.io answer the script requests anyway, so there is no third party in between.
With `-p` all requests go through the proxy, and the services see the proxy's address instead.

## Versions and caching

The first line of the output shows the version, e.g. `ipregion-fixed 2026.10.23.1`. Every change of `ipregion.sh` bumps
`SCRIPT_VERSION` (`YYYY.MM.DD.N`), and GitHub Actions fails the build if it was not bumped.

Each released version is a [GitHub release](https://github.com/XaksFlaX/ipregion-fixed/releases) tagged `v<version>`
with `ipregion.sh` and its SHA-256. `main` may be ahead of the latest release.

GitHub caches files under `raw.githubusercontent.com/.../main/...` for up to 5 minutes, so right after an update
the `main` link may still serve the previous version. Release links and links to a specific commit are never stale.

While the services are checked, the script reads the version of the latest release (the first 2 KB of its `ipregion.sh`).
If it is newer, the output ends with "A newer version is available" and the command to run it. JSON always carries
`latest_version` (`null` if GitHub could not be reached).
If GitHub is unreachable nothing is printed. `--no-update-check` turns this off.

## License

MIT, see [LICENSE](LICENSE). Copyright of the original script: Nikita Skryabin (vernette).

The table of ISO 3166 alpha-3 codes (plus CLDR's `XKK` for Kosovo) and the English country name variants in `ipregion.sh`
are derived from Unicode CLDR data, Copyright © 2001–2026 Unicode, Inc., under the Unicode License V3: see
[NOTICE-UNICODE](NOTICE-UNICODE).
