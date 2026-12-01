# ipregion-fixed

[English](README.md) | **Русский**

Bash-скрипт, который показывает, в какой стране ваш IP-адрес «видят» разные GeoIP-базы и популярные сервисы.
Удобно для проверки VPN и VPS: сразу видно, откроются ли YouTube Premium, ChatGPT, Claude, Gemini, Netflix и другие.

Это форк [Davoyan/ipregion](https://github.com/Davoyan/ipregion), который, в свою очередь, форк [оригинального скрипта](https://github.com/vernette/ipregion/).
Здесь исправлены утечки мимо прокси и установка пакетов без спроса, добавлены проверки доступности ChatGPT, Claude, Gemini,
Copilot, Grok и Netflix, возвращена проверка Disney+ из оригинала. Скрипт показывает, считается ли IP хостингом или VPN и какой
DNS-резолвер используется, а в конце печатает короткий итог. Проверки идут параллельно. Подробности ниже.

## Запуск

Последний [релиз](https://github.com/XaksFlaX/ipregion-fixed/releases):
```bash
bash <(curl -fsSL https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh)
```

Надёжнее: скачать релиз, сверить SHA-256, прочитать и запустить от обычного пользователя:
```bash
curl -fsSLO https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh
curl -fsSLO https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh.sha256
sha256sum -c ipregion.sh.sha256
less ipregion.sh
bash ipregion.sh
```

Версия в разработке из `main` (изменения, которые ещё не вышли в релизе):
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/XaksFlaX/ipregion-fixed/main/ipregion.sh)
```

### Пример вывода

VPS в Молдове, версия 2026.12.01.5 (IP-адреса и ASN скрыты):

![Пример вывода ipregion-fixed](docs/example-output.png)

Как читать:

- **Блоки** — Google and YouTube, AI assistants, Video, Music, Social, Closed to Russia, Other,
  затем GeoIP-базы, CDN и репутация IP.
- **Колонки** — одна и та же проверка по IPv4 и по IPv6. `N/A` в колонке IPv6 обычно значит, что у сервиса нет IPv6.
  У ip-api.com и ipquery.io его тоже нет, но они ищут любой адрес: про IPv6-адрес их спрашивают по IPv4
  (кроме ipapi.is: бесплатно он принимает 30 запросов в сутки с одного IP, а потом блокирует IP на сутки).
- **Коды стран** — где, по мнению сервиса, находится IP. Здесь мнения разошлись: примерно половина видит Молдову (`MD`), половина — Румынию (`RO`).
- **YouTube Premium / Music `No`** — Google видит Молдову, а там они не предоставляются.
- **ChatGPT / Claude / Gemini / Copilot Access `Yes`** — все четыре работают с этого IP; сами ChatGPT, Gemini и Copilot
  видят Молдову.
- **Netflix Catalog `Originals only`** — Netflix показывает здесь только свои сериалы.
- **Disney+ `No`** — Disney отказывает этому IP («Forbidden location»).
- **Reddit `Blocked`** — Reddit блокирует этот IP (обычно так с IP хостеров); Guest Access `No` — не открывается даже сайт.
- **Второй блок** — GeoIP-базы; **CDN** — страна и код аэропорта узла, с которого отдаётся видео.
  У ipapi.is здесь `N/A`: он заблокировал этот IP на сутки после 30 запросов (см. [Причина вместо N/A](#причина-вместо-na)).
- **[Блок сети](#репутация-ip-и-dns)** — все три источника видят адрес хостера, а proxycheck ещё и считает его VPN;
  DNS-резолвер — Google в Германии (проверяется один раз, поэтому в колонке IPv6 — `same as IPv4`).
- **Legend** — доля сервисов, которые видят каждую страну; считаются только коды стран.
- **[Итог](#итог)** — что работает и что нет, по каждому протоколу. Здесь видны два вида отказов: YouTube Premium и Music —
  из-за страны (Google видит Молдову), Netflix, Disney+ и Reddit — из-за того, что адрес хостерский и помечен как VPN.
  По IPv6 Prime Video, Reddit, Swagger, Redis и Dell — `Not checked`: у них нет IPv6.

## Что нового в этом форке

### Проверки доступности

| Строка | Значения | Как определяется |
|---|---|---|
| ChatGPT Access | `Yes` / `No` | `api.openai.com` отвечает `403 unsupported_country_region_territory` там, где ChatGPT не работает |
| Claude Access | `Yes` / `No` | API Anthropic без ключа отвечает `401` в поддерживаемых странах и `403 Request not allowed` в остальных |
| Netflix Catalog | `Full` / `Originals only` | открываются два лицензионных тайтла; если обоих нет, а контрольный открывается, Netflix показывает только свои сериалы (так бывает в некоторых странах и для IP, которые он считает прокси) |
| Disney+ | страна / `No` | регистрация устройства Disney+ сообщает, поддерживается ли регион и какую страну видит сервис; `No` и тогда, когда Disney отказывает этому IP с ошибкой «Forbidden location» (так бывает с IP хостеров даже в странах, где Disney+ работает) |
| Gemini Access | `Yes` / `No` | страна, которую видит Gemini (с той же страницы, что и для строки `Gemini`, запрошенной ещё раз; если Gemini её не сообщил — та, что видит Google), ищется в официальном [списке регионов, где доступен Gemini API](https://aistudio.google.com/docs/available-regions) (скачивается при каждом запуске) |
| Copilot Access | `Yes` / `No` | `copilot.microsoft.com` стоит за Cloudflare, который отвечает `error code: 1009` («доступ из страны запрещён») там, где Copilot не работает; в остальных странах перенаправляет на `copilot.com` |
| Grok Access | `Yes` / `No` | API xAI без ключа отвечает `401` там, где Grok работает, и `403` «This service is not available in your region.» в остальных странах |

Строки `Gemini` и `Copilot` показывают страну, которую видит сам сервис. Gemini: в данных страницы `gemini.google.com`
она записана трёхбуквенным кодом ISO (`DEU`), который встроенная таблица из Unicode CLDR превращает в `DE` (этот же шаблон
ищут oneclickvirt/UnlockTests и lmc999/RegionRestrictionCheck). Copilot: регион,
который `copilot.microsoft.com/c/api/user` сообщает анонимному посетителю (`regionCode`); там, где Copilot запрещён, строка — `Blocked`.

Disney+ и Gemini Access взяты из [оригинального скрипта](https://github.com/vernette/ipregion/) (в форке Davoyan обе проверки убрали):
Disney+ — с тем же запросом, Gemini — с той же идеей (список регионов Google, сравнение названий по словам), но без скачивания
словаря названий CLDR. Ещё из оригинала: две GeoIP-базы (ip2location.io, ifconfig.co), `Cloudflare CDN`
(дата-центр Cloudflare, который обслуживает этот IP, например `DE (FRA)`; если `speed.cloudflare.com/meta` не сообщает
дата-центр для адреса, код аэропорта берётся из `/cdn-cgi/trace`) и `Microsoft (account)` (страна, которую
видит login.live.com; строка Bing использует его только как последний запасной источник). Perplexity не проверяется: его API отвечает одинаково из России и из Нидерландов, а сайт закрыт
защитой от ботов, так что признака региона нет.

### Закрыты для России

Сервисы, которые сами закрылись для России (из списка геоблока [vernette/censorcheck](https://github.com/vernette/censorcheck)):
Patreon, Snyk, Swagger, Graylog, Redis, Notion и Dell. Каждый проверен из России, Нидерландов и Германии и оставлен, только если
России он отвечает HTTP 403, а остальным — нет. `Yes` — сайт открывается, `Blocked` — 403 для этого IP, `Captcha` — вместо ответа
проверка Cloudflare на робота («Just a moment...»); при 403 запрос повторяется до трёх раз, прежде чем считаться блокировкой
(один узел Cloudflare может отказать там, где следующий пропустит). Сервер за границей
тоже может получить `Blocked`, если какие-то базы считают его IP российским: на нашем сервере Aeza в Нидерландах Patreon отвечает 403.

### Репутация IP и DNS

Большинство отказов (Reddit, Disney+, Netflix только со своими сериалами) связаны не со страной, а с тем, что IP принадлежит
хостеру или считается VPN. После строк CDN идёт блок, который показывает, как видят IP:

| Строка | Значения | Источник |
|---|---|---|
| Network (ipinfo) | `Hosting` / `ISP` / `Business` / `Education`, а при пометке ещё `VPN`, `Proxy`, `Tor`, `Relay`, например `Hosting, VPN` | ipinfo.io: тот же ответ бесплатного виджета, что и для строки ipinfo.io, запрашивается один раз на протокол и по этому же протоколу (для IPv6 — `v6.ipinfo.io`): без ограничений ipinfo отвечает только про адрес, с которого пришёл запрос, а на поиск чужих адресов есть небольшая суточная квота |
| Hosting (ip-api) | `Yes` / `No` | ip-api.com |
| VPN/Proxy (proxycheck) | `No` / `VPN` / `Proxy` / … | proxycheck.io (бесплатно: 100 запросов в сутки с одного IP) |
| Risk (Scamalytics) | `0, Low` … `100, Very High` | оценка мошенничества с публичной страницы Scamalytics (без ключа и посредников); по таким оценкам многие сервисы решают, показывать ли капчу. В итоге пометкой считается только риск выше Low |
| DNS resolver | страна и провайдер, например `DE Google` | edns.ip-api.com: какой резолвер запросил случайное имя. Собственный DoH скрипта здесь не используется, поэтому это системный резолвер (или резолвер прокси при `-p`). Проверяется один раз: в колонке IPv6 — `same as IPv4` (у edns.ip-api.com нет IPv6, поэтому с `-6` будет `N/A`) |

### Итог

После легенды скрипт печатает короткий вывод по каждому протоколу:

```text
Summary (IPv4)
Works           Google Search, ChatGPT, Claude, Gemini, Copilot, Grok, Prime Video, Spotify, Patreon, Snyk, Swagger, Graylog, Redis, Notion, Dell
Not available   YouTube Premium, YouTube Music, Netflix (Originals only), Disney+, Reddit
IP flagged as   Hosting (ipinfo), Hosting (ip-api), VPN (proxycheck)
```

`Works` — работает, `Not available` — не работает, `Not checked` — сервис не дал ответа (N/A, Timeout, RateLimited),
`IP flagged as` — кем и как помечен IP.

### Причина вместо `N/A`

Если проверка не получила ответа, в строке написано почему:

- `Blocked` — сервис ответил HTTP 403 (у Reddit это его страница «blocked by network security», обычная для IP дата-центров);
- `RateLimited` — HTTP 429, с этого IP слишком много запросов;
- `Timeout` — ответа не дождались;
- `N/A` — всё остальное: страница ошибки, сервис поменял API, сервис отвергает соединение (так, например, ipapi.is
  блокирует IP на сутки после 30 запросов) или у него нет адреса этой версии IP.

Строки с ответом `Yes` / `No` (Reddit Guest Access, Spotify Signup, YouTube Premium и Music, Netflix Catalog,
Google Search Captcha) отвечают так, только если сервис действительно ответил: при странице ошибки, таймауте или
неудачном соединении ячейка пустая и в ней причина (до 2026.12.01.5 некоторые из них показывали тогда `Yes` или `No`).
Google Search Captcha — `Yes`, когда Google отправляет IP на свою страницу капчи `/sorry/` или отвечает 429.

### Быстрее

Проверки идут по 6 одновременно (`-P N` — изменить, `-P 1` — по одной, как раньше). На наших серверах полный прогон
занимает 12–19 секунд вместо 22–47 по одному, результаты при этом те же.

Версия скрипта печатается в шапке вывода и в JSON (`script_version`).

### CDN снова в таблице

`YouTube CDN` и `Netflix CDN` проверялись при каждом запуске, но не выводились. Теперь они идут после GeoIP-баз.
Это страна узла, с которого этому IP отдают видео, и, как у `Cloudflare CDN`, код аэропорта узла, например `DE (FRA)`
(видно, далеко ли сервер от него), поэтому в легенде они не учитываются. Разбираются имена узлов YouTube у самого Google, у провайдеров
и в Google Global Cache (последний шаблон взят из vernette/ipregion).

## Что исправлено

По сравнению с [Davoyan/ipregion@a85abbf](https://github.com/Davoyan/ipregion/blob/a85abbf739e07b1162bee066d756be1e4b9bfcc0/ipregion.sh):

- **Прокси больше не протекает.** Все запросы идут через одну функцию, поэтому `-p` и `-i` действуют везде
  (раньше мимо них ходили проверка DoH, Spotify Signup, Bing, Steam, PlayStation, Amazon Prime, Google Play и restcountries.com).
  Прокси подключается как `socks5h://`, то есть DNS тоже идёт через него; при заданном прокси DoH не используется.
- **Никакой установки пакетов без спроса.** Без терминала (`ssh host 'bash -s'`, cron) старый скрипт пропускал вопрос
  «установить?» и выполнял `apt install -y` от root. Теперь он останавливается и выводит команду для ручной установки.
  В терминале сначала показывает точную команду установки и спрашивает (по умолчанию — «нет»).
- **Установка аккуратнее:** без `NEEDRESTART_MODE=a` (службы не перезапускаются молча), `column` ставится из
  `bsdextrautils`/`bsdmainutils` вместо переустановки `util-linux`, а на Arch — `pacman -S --needed` вместо частичного обновления `-Syy`.
- **Внешний IP подтверждают два разных сервиса** (`ifconfig.me` был в списке дважды, второй заменён на `icanhazip.com`).
- **Исправлены проверки:** определение блокировки в Amazon Prime, запрос к 2ip.io, ipapi.is (API теперь отдаёт только название страны),
  коды рынков Bing вроде `XL` и `WW` (вместо них берётся страна, которую сам Bing присвоил IP, — `RevIpCC` на странице, —
  или страна поискового рынка, который он выбрал, например `es-pa` → `PA`; страна из login.live.com — только если нет ни того, ни другого), имена узлов YouTube CDN вида `tzfraa-cd`; неизвестный код аэропорта больше не выводится как `null`;
  последний запасной вариант строки Google (название страны в Google Play) сопоставляется локально: restcountries.com закрыл API v3.1
  (понимаются и написания Google вроде `South Korea`, `Czechia` или `Bosnia &amp; Herzegovina`).
- **Reddit показывает `Blocked`** вместо пустого значения, когда отвечает страницей блокировки. С домашних IP показывает страну.
- **ipapi.co исключён:** IP дата-центров он отвечает `429 RateLimited`.
- В легенде считаются только коды стран, так что `Yes`, `No`, `Blocked` и подобные значения не попадают в «страны».
- Временные файлы удаляются в любом режиме, мёртвый код убран.
- При каждом пуше и пул-реквесте с изменением `ipregion.sh` GitHub Actions запускают [ShellCheck](https://www.shellcheck.net/)
  и проверяют, что `SCRIPT_VERSION` в формате `ГГГГ.ММ.ДД.N` и выросла; тег релиза должен с ней совпадать.

## Что добавил форк Davoyan

По сравнению с оригиналом в [Davoyan/ipregion](https://github.com/Davoyan/ipregion):

- **Улучшено определение IPv6** — раньше в некоторых случаях работало ненадёжно.
- **Исправлены зависания** на некоторых сервисах.
- **Выровнена таблица вывода.**
- **Проверки YouTube и Google разделены** — иногда они показывают разные регионы.
- **Правильно определяется Google China (CN).**
- **Добавлены сервисы:** 2ip.io, YouTube Music, Bing и Amazon Prime.
- **ASN по базе MaxMind** — так же, как в [IPQuality](https://github.com/xykt/IPQuality/).
- **CDN убраны из группы по умолчанию** — при необходимости проверяются отдельно.
- **Понятный вывод:** названия стран вместо одних кодов и проценты по сервисам.
- **Исправлены мелкие ошибки**, например скрипт нельзя было прервать во время работы.

Список выше пересказывает README Davoyan. В этом форке строки CDN снова выводятся в общей таблице (см. выше),
а ASN берётся из ответа ipinfo.io, а не с сервера автора IPQuality (см. [Приватность](#приватность)).

## Возможности

- Проверка местоположения IP по нескольким публичным GeoIP-базам
- Результаты и от GeoIP-баз, и от популярных сервисов (YouTube, Netflix, Twitch и др.)
- IPv4 и IPv6 (можно проверять по отдельности)
- Работа через SOCKS5-прокси и через выбранный сетевой интерфейс
- Вывод в JSON для автоматизации
- Цветная таблица, которую легко читать

## Что нужно для работы

- bash 4 или новее (с 4.3 проверки идут параллельно)
- curl
- jq
- `column`: из util-linux, а в Debian и Ubuntu — из bsdextrautils или bsdmainutils
- GNU grep (`grep -P`), sed и coreutils (`timeout`), как в любом Linux
- `ip` (iproute2), необязательно: без него поддержку IPv6 определяют сами запросы внешнего адреса

Если чего-то не хватает, скрипт покажет точную команду установки и спросит, выполнить ли её.

## Коды стран

Скрипт выводит коды стран в формате ISO 3166-1 alpha-2 (например, RU, US, DE).
В обычном выводе рядом с кодом показываются **название страны** и **доля сервисов**, которые её видят.

Код можно проверить на сайте ISO: [https://www.iso.org/obp/ui/#search/code/](https://www.iso.org/obp/ui/#search/code/)

## Примеры

```bash
# Опции работают и при запуске прямо с GitHub
bash <(curl -fsSL https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh) --group primary

# Справка
bash ipregion.sh --help

# Все проверки с настройками по умолчанию
bash ipregion.sh

# Только GeoIP-базы
bash ipregion.sh --group primary

# Только CDN
bash ipregion.sh --group cdn

# Только репутация IP (хостинг/VPN) и DNS-резолвер
bash ipregion.sh --group network

# Только популярные сервисы
bash ipregion.sh --group custom

# Только IPv4
bash ipregion.sh --ipv4

# Только IPv6
bash ipregion.sh --ipv6

# Через SOCKS5-прокси
bash ipregion.sh --proxy 127.0.0.1:1080

# Через конкретный сетевой интерфейс
bash ipregion.sh --interface eth1

# Время ожидания ответа, секунд
bash ipregion.sh --timeout 20

# Проверять сервисы по одному, а не по 6 сразу
bash ipregion.sh --parallel 1

# Результат в JSON
bash ipregion.sh --json

# Подробный журнал
bash ipregion.sh --verbose
```

Все опции из справки (`-h, --help`) можно сочетать.

## Опции

```
Usage: ipregion.sh [OPTIONS]

Options:
  -h, --help           Справка
  -v, --verbose        Подробный журнал
  -j, --json           Вывод в JSON
  -g, --group GROUP    Только одна группа: 'primary', 'custom', 'cdn', 'network' или 'all' (по умолчанию all)
  -t, --timeout SEC    Время ожидания ответа в секундах (по умолчанию 6)
  -4, --ipv4           Только IPv4
  -6, --ipv6           Только IPv6
  -p, --proxy ADDR     SOCKS5-прокси (host:port)
  -i, --interface IF   Сетевой интерфейс (например, eth1)
  -P, --parallel N     Сколько сервисов проверять одновременно (по умолчанию 6, 1 — по одному)
      --no-update-check  Не проверять на GitHub, вышла ли новая версия
```

### Коды выхода

- `0` — готово, даже если какие-то сервисы не ответили;
- `1` — неверная опция, не удалось узнать внешний IP (нет сети, не работает прокси или интерфейс) или создать временную папку,
  bash старше 4 или не хватает зависимостей, которые не стали ставить;
- `130` / `143` / `129` — прервано через Ctrl-C / SIGTERM / закрытие терминала (фоновые проверки тоже останавливаются).

## Приватность

Каждая проверка — это запрос к чужому сервису, поэтому эти сервисы видят IP-адрес сервера (большинство запросов
идёт с User-Agent браузера, остальные — с User-Agent curl).
Больше ничего не отправляется: ни имя сервера, ни файлы и настройки, ни результаты; нет счётчиков запусков и выгрузки отчётов.

Кто видит IP при запуске:

- проверяемые сервисы (Google, Netflix, ChatGPT, Reddit…) — в этом и смысл проверки;
- GeoIP-базы и базы репутации (MaxMind, ipinfo, ip-api, proxycheck, Scamalytics…) — получают адрес в запросе;
  ip-api.com, ipquery.io, proxycheck.io и scamalytics.com получают IPv6-адрес в запросе по IPv4 (у первых двух нет IPv6,
  а строки репутации идут по IPv4, когда IPv4-адрес есть) и могут связать оба адреса сервера;
- служебные: ident.me, ifconfig.me, ipify и icanhazip (внешний IP), edns.ip-api.com (DNS-резолвер),
  GitHub (проверка новой версии, отключается `--no-update-check`);
- DNS-резолвер (DNS-over-HTTPS): имена резолвятся через Cloudflare `1.1.1.1` (если он недоступен — через Quad9, OpenDNS
  или AdGuard, а если не ответил ни один — через системный резолвер), и он видит, какие имена ищет скрипт; с `-p` имена резолвит прокси;
- air-port-codes.com получает код аэропорта (и, как любой сервис, видит IPv4-адрес сервера).

Раньше ASN запрашивался у ipinfo.check.place (сервер автора IPQuality), а запасным был geoip.oxl.app; теперь он берётся
из ответа ipinfo.io, который скрипт и так получает, без посредников. С `-p` все запросы идут через прокси,
и сервисы видят адрес прокси.

## Версии и кэш

В первой строке вывода указана версия, например `ipregion-fixed 2026.10.23.1`. С каждым изменением `ipregion.sh`
поднимается `SCRIPT_VERSION` (`ГГГГ.ММ.ДД.N`), а GitHub Actions не пропускает изменение, если версию забыли поднять.

Каждая выпущенная версия — это [релиз на GitHub](https://github.com/XaksFlaX/ipregion-fixed/releases) с тегом `v<версия>`,
файлом `ipregion.sh` и его SHA-256. В `main` могут быть изменения, которые ещё не вошли в релиз.

GitHub кэширует файлы по ссылкам `raw.githubusercontent.com/.../main/...` до 5 минут, поэтому сразу после обновления
ссылка на `main` может ещё отдавать прошлую версию. Ссылки на релиз и на конкретный коммит всегда актуальны.

Пока идут проверки, скрипт узнаёт номер последнего релиза (читает первые 2 КБ его `ipregion.sh`).
Если он новее, в конце вывода появится «A newer version is available» и команда для запуска. В JSON поле `latest_version`
есть всегда (`null`, если GitHub не ответил).
Если GitHub недоступен, скрипт ничего не пишет. Отключить: `--no-update-check`.

## Лицензия

MIT, см. [LICENSE](LICENSE). Авторские права на исходный скрипт: Nikita Skryabin (vernette).

Таблица трёхбуквенных кодов ISO 3166 (и код CLDR `XKK` для Косово) и английские варианты названий стран в `ipregion.sh`
получены из данных Unicode CLDR, Copyright © 2001–2026 Unicode, Inc., по лицензии Unicode License V3: см.
[NOTICE-UNICODE](NOTICE-UNICODE).
