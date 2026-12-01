#!/usr/bin/env bash

# Associative arrays, ${var,,} and mapfile need bash 4 (macOS ships 3.2). Plain [ ] so that the
# check itself runs in old shells too
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "ipregion.sh needs bash 4 or newer (this is ${BASH_VERSION:-not bash})" >&2
  exit 1
fi

# print_cell strips color codes with an extended pattern: +([0-9;])
shopt -s extglob

# YYYY.MM.DD.N, N = change of the day. Bump on every change of this file (CI checks it)
SCRIPT_VERSION="2026.12.01.5"
SCRIPT_URL="https://github.com/XaksFlaX/ipregion-fixed"
DEPENDENCIES=("jq" "curl" "util-linux")
USER_AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/135.0.0.0 Safari/537.36"
# One temporary directory for the spinner, per-request statuses and parallel results
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ipregion_XXXXXX") || WORK_DIR=""
# Without it every "$WORK_DIR/..." would be a file in the root directory
if [[ -z "$WORK_DIR" || ! -d "$WORK_DIR" ]]; then
  echo "ipregion.sh: cannot create a temporary directory in ${TMPDIR:-/tmp}" >&2
  exit 1
fi
SPINNER_SERVICE_FILE="$WORK_DIR/spinner"
trap 'rm -rf "$WORK_DIR"' EXIT

SPOTIFY_API_KEY="142b583129b2df829de3656f9eb484e6"
SPOTIFY_CLIENT_ID="9a8d2f0ce77a4e248bb71fefcb557637"

# Google's list of regions where the Gemini API is available, one "* Country" per line
# (the list moved from ai.google.dev, and its items changed from "- " to "* ")
GEMINI_REGIONS_URL="https://aistudio.google.com/docs/available-regions.md.txt"

# Countries whose name in Google's list differs from COUNTRY_NAMES word by word
declare -A GEMINI_REGION_NAMES=(
  [TR]="Türkiye"
  [VA]="Vatican City"
  [LA]="Laos"
  [BQ]="Caribbean Netherlands"
  [SY]="Syria"
  [ST]="São Tomé and Príncipe"
)

# True when $name matches a "* Region" (or "- Region") line of $md: one set of significant words contains the other
# ("Korea (Republic of)" matches "South Korea", "Congo" matches "Republic of the Congo")
GEMINI_MATCH_FILTER='
  def stopwords: ["the", "of", "and", "republic", "island", "islands", "saint", "st"];
  def words: ascii_downcase | [splits("[^\\p{L}]+")] | map(select(. != "" and (IN(stopwords[]) | not))) | unique;
  ($name | words) as $wanted
  | ($wanted | length) > 0
    and ([$md | split("\n")[] | select(startswith("* ") or startswith("- ")) | .[2:] | words]
         | any(. as $region | (($wanted - $region) | length) == 0 or (($region - $wanted) | length) == 0))
'

# Public key of the Disney+ Android app, as used by vernette/ipregion
DISNEY_PLUS_API_KEY="ZGlzbmV5JmFuZHJvaWQmMS4wLjA.bkeb0m230uUhv8qrAXuNu39tbE_mD5EEhM_NAcohjyA"
DISNEY_PLUS_JSON_BODY='{"query":"\n     mutation registerDevice($registerDevice: RegisterDeviceInput!) {\n       registerDevice(registerDevice: $registerDevice) {\n         __typename\n       }\n     }\n     ","variables":{"registerDevice":{"applicationRuntime":"android","attributes":{"operatingSystem":"Android","operatingSystemVersion":"13"},"deviceFamily":"android","deviceLanguage":"en","deviceProfile":"phone","devicePlatformId":"android"}},"operationName":"registerDevice"}'

VERBOSE=false
JSON_OUTPUT=false
GROUPS_TO_SHOW="all"
CURL_TIMEOUT=6
CURL_RETRIES=1
PARALLEL_JOBS=6
UPDATE_CHECK=true
# The script of the latest GitHub release: the update notice compares with released versions,
# not with whatever is on main
UPDATE_CHECK_URL="https://github.com/XaksFlaX/ipregion-fixed/releases/latest/download/ipregion.sh"
UPDATE_CHECK_PID=""
# Background check jobs, for on_signal
CHECK_PIDS=()
LATEST_VERSION=""
IPV4_ONLY=false
IPV6_ONLY=false
PROXY_ADDR=""
INTERFACE_NAME=""

RESULT_JSON=""
ARR_PRIMARY=()
ARR_CUSTOM=()
ARR_CDN=()
ARR_NETWORK=()

COLOR_HEADER="1;36"
COLOR_SERVICE="0;92"
COLOR_HEART="1;31"
COLOR_URL="1;90"
COLOR_ASN="1;33"
COLOR_TABLE_HEADER="1;97"
COLOR_TABLE_VALUE="1"
COLOR_NULL="0;90"
COLOR_ERROR="1;31"
COLOR_WARN="1;33"
COLOR_INFO="1;36"
COLOR_RESET="0"

LOG_INFO="INFO"
LOG_WARN="WARNING"
LOG_ERROR="ERROR"

SELECTED_DOH_ARGS=()

declare -A DEPENDENCY_COMMANDS=(
  [jq]="jq"
  [curl]="curl"
  [util-linux]="column"
)

declare -A COUNTRY_NAMES=(
  [AF]="Afghanistan"
  [AX]="Åland Islands"
  [AL]="Albania"
  [DZ]="Algeria"
  [AS]="American Samoa"
  [AD]="Andorra"
  [AO]="Angola"
  [AI]="Anguilla"
  [AQ]="Antarctica"
  [AG]="Antigua and Barbuda"
  [AR]="Argentina"
  [AM]="Armenia"
  [AW]="Aruba"
  [AU]="Australia"
  [AT]="Austria"
  [AZ]="Azerbaijan"
  [BS]="Bahamas"
  [BH]="Bahrain"
  [BD]="Bangladesh"
  [BB]="Barbados"
  [BY]="Belarus"
  [BE]="Belgium"
  [BZ]="Belize"
  [BJ]="Benin"
  [BM]="Bermuda"
  [BT]="Bhutan"
  [BO]="Bolivia"
  [BQ]="Bonaire, Sint Eustatius and Saba"
  [BA]="Bosnia and Herzegovina"
  [BW]="Botswana"
  [BV]="Bouvet Island"
  [BR]="Brazil"
  [IO]="British Indian Ocean Territory"
  [BN]="Brunei Darussalam"
  [BG]="Bulgaria"
  [BF]="Burkina Faso"
  [BI]="Burundi"
  [CV]="Cabo Verde"
  [KH]="Cambodia"
  [CM]="Cameroon"
  [CA]="Canada"
  [KY]="Cayman Islands"
  [CF]="Central African Republic"
  [TD]="Chad"
  [CL]="Chile"
  [CN]="China"
  [CX]="Christmas Island"
  [CC]="Cocos (Keeling) Islands"
  [CO]="Colombia"
  [KM]="Comoros"
  [CG]="Congo"
  [CD]="Congo (Democratic Republic of the)"
  [CK]="Cook Islands"
  [CR]="Costa Rica"
  [CI]="Côte d'Ivoire"
  [HR]="Croatia"
  [CU]="Cuba"
  [CW]="Curaçao"
  [CY]="Cyprus"
  [CZ]="Czech Republic"
  [DK]="Denmark"
  [DJ]="Djibouti"
  [DM]="Dominica"
  [DO]="Dominican Republic"
  [EC]="Ecuador"
  [EG]="Egypt"
  [SV]="El Salvador"
  [GQ]="Equatorial Guinea"
  [ER]="Eritrea"
  [EE]="Estonia"
  [SZ]="Eswatini"
  [ET]="Ethiopia"
  [FK]="Falkland Islands (Malvinas)"
  [FO]="Faroe Islands"
  [FJ]="Fiji"
  [FI]="Finland"
  [FR]="France"
  [GF]="French Guiana"
  [PF]="French Polynesia"
  [TF]="French Southern Territories"
  [GA]="Gabon"
  [GM]="Gambia"
  [GE]="Georgia"
  [DE]="Germany"
  [GH]="Ghana"
  [GI]="Gibraltar"
  [GR]="Greece"
  [GL]="Greenland"
  [GD]="Grenada"
  [GP]="Guadeloupe"
  [GU]="Guam"
  [GT]="Guatemala"
  [GG]="Guernsey"
  [GN]="Guinea"
  [GW]="Guinea-Bissau"
  [GY]="Guyana"
  [HT]="Haiti"
  [HM]="Heard Island and McDonald Islands"
  [VA]="Holy See"
  [HN]="Honduras"
  [HK]="Hong Kong"
  [HU]="Hungary"
  [IS]="Iceland"
  [IN]="India"
  [ID]="Indonesia"
  [IR]="Iran"
  [IQ]="Iraq"
  [IE]="Ireland"
  [IM]="Isle of Man"
  [IL]="Israel"
  [IT]="Italy"
  [JM]="Jamaica"
  [JP]="Japan"
  [JE]="Jersey"
  [JO]="Jordan"
  [KZ]="Kazakhstan"
  [KE]="Kenya"
  [KI]="Kiribati"
  [KP]="Korea (Democratic People's Republic of)"
  [KR]="Korea (Republic of)"
  [KW]="Kuwait"
  [KG]="Kyrgyzstan"
  [LA]="Lao People's Democratic Republic"
  [LV]="Latvia"
  [LB]="Lebanon"
  [LS]="Lesotho"
  [LR]="Liberia"
  [LY]="Libya"
  [LI]="Liechtenstein"
  [LT]="Lithuania"
  [LU]="Luxembourg"
  [MO]="Macao"
  [MG]="Madagascar"
  [MW]="Malawi"
  [MY]="Malaysia"
  [MV]="Maldives"
  [ML]="Mali"
  [MT]="Malta"
  [MH]="Marshall Islands"
  [MQ]="Martinique"
  [MR]="Mauritania"
  [MU]="Mauritius"
  [YT]="Mayotte"
  [MX]="Mexico"
  [FM]="Micronesia (Federated States of)"
  [MD]="Moldova"
  [MC]="Monaco"
  [MN]="Mongolia"
  [ME]="Montenegro"
  [MS]="Montserrat"
  [MA]="Morocco"
  [MZ]="Mozambique"
  [MM]="Myanmar"
  [NA]="Namibia"
  [NR]="Nauru"
  [NP]="Nepal"
  [NL]="Netherlands"
  [NC]="New Caledonia"
  [NZ]="New Zealand"
  [NI]="Nicaragua"
  [NE]="Niger"
  [NG]="Nigeria"
  [NU]="Niue"
  [NF]="Norfolk Island"
  [MK]="North Macedonia"
  [MP]="Northern Mariana Islands"
  [NO]="Norway"
  [OM]="Oman"
  [PK]="Pakistan"
  [PW]="Palau"
  [PS]="Palestine"
  [PA]="Panama"
  [PG]="Papua New Guinea"
  [PY]="Paraguay"
  [PE]="Peru"
  [PH]="Philippines"
  [PN]="Pitcairn"
  [PL]="Poland"
  [PT]="Portugal"
  [PR]="Puerto Rico"
  [QA]="Qatar"
  [RE]="Réunion"
  [RO]="Romania"
  [RU]="Russia"
  [RW]="Rwanda"
  [BL]="Saint Barthélemy"
  [SH]="Saint Helena"
  [KN]="Saint Kitts and Nevis"
  [LC]="Saint Lucia"
  [MF]="Saint Martin (French part)"
  [PM]="Saint Pierre and Miquelon"
  [VC]="Saint Vincent and the Grenadines"
  [WS]="Samoa"
  [SM]="San Marino"
  [ST]="Sao Tome and Principe"
  [SA]="Saudi Arabia"
  [SN]="Senegal"
  [RS]="Serbia"
  [SC]="Seychelles"
  [SL]="Sierra Leone"
  [SG]="Singapore"
  [SX]="Sint Maarten (Dutch part)"
  [SK]="Slovakia"
  [SI]="Slovenia"
  [SB]="Solomon Islands"
  [SO]="Somalia"
  [ZA]="South Africa"
  [GS]="South Georgia and the South Sandwich Islands"
  [SS]="South Sudan"
  [ES]="Spain"
  [LK]="Sri Lanka"
  [SD]="Sudan"
  [SR]="Suriname"
  [SJ]="Svalbard and Jan Mayen"
  [SE]="Sweden"
  [CH]="Switzerland"
  [SY]="Syrian Arab Republic"
  [TW]="Taiwan"
  [TJ]="Tajikistan"
  [TZ]="Tanzania"
  [TH]="Thailand"
  [TL]="Timor-Leste"
  [TG]="Togo"
  [TK]="Tokelau"
  [TO]="Tonga"
  [TT]="Trinidad and Tobago"
  [TN]="Tunisia"
  [TR]="Turkey"
  [TM]="Turkmenistan"
  [TC]="Turks and Caicos Islands"
  [TV]="Tuvalu"
  [UG]="Uganda"
  [UA]="Ukraine"
  [AE]="United Arab Emirates"
  [GB]="United Kingdom"
  [US]="United States"
  [UM]="United States Minor Outlying Islands"
  [UY]="Uruguay"
  [UZ]="Uzbekistan"
  [VU]="Vanuatu"
  [VE]="Venezuela"
  [VN]="Vietnam"
  [VG]="Virgin Islands (British)"
  [VI]="Virgin Islands (U.S.)"
  [WF]="Wallis and Futuna"
  [EH]="Western Sahara"
  [YE]="Yemen"
  [ZM]="Zambia"
  [ZW]="Zimbabwe"
  [XK]="Kosovo"
  [EU]="European Union"
  [WW]="Worldwide"
)

# ISO 3166 alpha-3 -> alpha-2 for the codes of COUNTRY_NAMES (plus CLDR's XKK for Kosovo): Gemini reports
# its country as an alpha-3 code. Derived from Unicode CLDR 49 (codeMappings), Copyright © 2001–2026
# Unicode, Inc., Unicode License V3: https://github.com/XaksFlaX/ipregion-fixed/blob/main/NOTICE-UNICODE
declare -A COUNTRY_ALPHA3=()
for _pair in \
  ABW:AW AFG:AF AGO:AO AIA:AI ALA:AX ALB:AL AND:AD ARE:AE ARG:AR ARM:AM ASM:AS ATA:AQ ATF:TF \
  ATG:AG AUS:AU AUT:AT AZE:AZ BDI:BI BEL:BE BEN:BJ BES:BQ BFA:BF BGD:BD BGR:BG BHR:BH BHS:BS \
  BIH:BA BLM:BL BLR:BY BLZ:BZ BMU:BM BOL:BO BRA:BR BRB:BB BRN:BN BTN:BT BVT:BV BWA:BW CAF:CF \
  CAN:CA CCK:CC CHE:CH CHL:CL CHN:CN CIV:CI CMR:CM COD:CD COG:CG COK:CK COL:CO COM:KM CPV:CV \
  CRI:CR CUB:CU CUW:CW CXR:CX CYM:KY CYP:CY CZE:CZ DEU:DE DJI:DJ DMA:DM DNK:DK DOM:DO DZA:DZ \
  ECU:EC EGY:EG ERI:ER ESH:EH ESP:ES EST:EE ETH:ET FIN:FI FJI:FJ FLK:FK FRA:FR FRO:FO FSM:FM \
  GAB:GA GBR:GB GEO:GE GGY:GG GHA:GH GIB:GI GIN:GN GLP:GP GMB:GM GNB:GW GNQ:GQ GRC:GR GRD:GD \
  GRL:GL GTM:GT GUF:GF GUM:GU GUY:GY HKG:HK HMD:HM HND:HN HRV:HR HTI:HT HUN:HU IDN:ID IMN:IM \
  IND:IN IOT:IO IRL:IE IRN:IR IRQ:IQ ISL:IS ISR:IL ITA:IT JAM:JM JEY:JE JOR:JO JPN:JP KAZ:KZ \
  KEN:KE KGZ:KG KHM:KH KIR:KI KNA:KN KOR:KR KWT:KW LAO:LA LBN:LB LBR:LR LBY:LY LCA:LC LIE:LI \
  LKA:LK LSO:LS LTU:LT LUX:LU LVA:LV MAC:MO MAF:MF MAR:MA MCO:MC MDA:MD MDG:MG MDV:MV MEX:MX \
  MHL:MH MKD:MK MLI:ML MLT:MT MMR:MM MNE:ME MNG:MN MNP:MP MOZ:MZ MRT:MR MSR:MS MTQ:MQ MUS:MU \
  MWI:MW MYS:MY MYT:YT NAM:NA NCL:NC NER:NE NFK:NF NGA:NG NIC:NI NIU:NU NLD:NL NOR:NO NPL:NP \
  NRU:NR NZL:NZ OMN:OM PAK:PK PAN:PA PCN:PN PER:PE PHL:PH PLW:PW PNG:PG POL:PL PRI:PR PRK:KP \
  PRT:PT PRY:PY PSE:PS PYF:PF QAT:QA REU:RE ROU:RO RUS:RU RWA:RW SAU:SA SDN:SD SEN:SN SGP:SG \
  SGS:GS SHN:SH SJM:SJ SLB:SB SLE:SL SLV:SV SMR:SM SOM:SO SPM:PM SRB:RS SSD:SS STP:ST SUR:SR \
  SVK:SK SVN:SI SWE:SE SWZ:SZ SXM:SX SYC:SC SYR:SY TCA:TC TCD:TD TGO:TG THA:TH TJK:TJ TKL:TK \
  TKM:TM TLS:TL TON:TO TTO:TT TUN:TN TUR:TR TUV:TV TWN:TW TZA:TZ UGA:UG UKR:UA UMI:UM URY:UY \
  USA:US UZB:UZ VAT:VA VCT:VC VEN:VE VGB:VG VIR:VI VNM:VN VUT:VU WLF:WF WSM:WS XKK:XK YEM:YE \
  ZAF:ZA ZMB:ZM ZWE:ZW \
  ; do
  COUNTRY_ALPHA3[${_pair%%:*}]=${_pair#*:}
done
unset _pair

# English names that Google uses (as Unicode CLDR 49 does) where COUNTRY_NAMES has another form,
# for country names read from pages (Google Play). Copyright © 2001–2026 Unicode, Inc., see NOTICE-UNICODE
declare -A COUNTRY_ALIASES=(
  [BN]="Brunei"
  [CV]="Cape Verde"
  [CG]="Congo - Brazzaville"
  [CD]="Congo - Kinshasa"
  [CI]="Côte d’Ivoire"
  [CZ]="Czechia"
  [FK]="Falkland Islands"
  [TF]="French Southern and Antarctic Lands"
  [HK]="Hong Kong SAR China"
  [KP]="North Korea"
  [KR]="South Korea"
  [MO]="Macao SAR China"
  [FM]="Micronesia"
  [MM]="Myanmar (Burma)"
  [PS]="Palestinian Territories"
  [PN]="Pitcairn Islands"
  [SH]="St. Helena, Ascension & Tristan da Cunha"
  [MF]="St. Martin"
  [VC]="St. Vincent & Grenadines"
  [SX]="Sint Maarten"
  [GS]="South Georgia & South Sandwich Islands"
  [UM]="U.S. Outlying Islands"
  [VG]="British Virgin Islands"
  [VI]="U.S. Virgin Islands"
)

# A country name in one comparable form: lower case, "&amp;"/"&" -> "and", "St." -> "saint",
# "&#39;" and a typographic apostrophe -> "'", no leading "the", single spaces. The result is in REPLY
normalize_country_name() {
  local n="${1,,}" apostrophe="'" IFS=$' \t\n\r'
  local -a words
  # "&amp;" straight to "and": in bash 5.2 an "&" in the replacement would mean the matched text
  n="${n//&amp;/ and }"
  n="${n//&#39;/$apostrophe}"
  n="${n//&/ and }"
  n="${n//’/$apostrophe}"
  n="${n//st. /saint }"
  # Words joined by single spaces. Not ${n//+([[:space:]])/ }: that extglob takes cubic time on a
  # long answer (a 1000-character string took 9 s)
  read -r -d '' -a words <<<"$n"
  n="${words[*]}"
  n="${n#the }"
  REPLY="$n"
}

# Normalized name -> code, from COUNTRY_NAMES, the Gemini spellings and COUNTRY_ALIASES
declare -A COUNTRY_BY_NAME=()
for _code in "${!COUNTRY_NAMES[@]}"; do
  for _name in "${COUNTRY_NAMES[$_code]}" "${GEMINI_REGION_NAMES[$_code]:-}" "${COUNTRY_ALIASES[$_code]:-}"; do
    [[ -n "$_name" ]] || continue
    normalize_country_name "$_name"
    COUNTRY_BY_NAME[$REPLY]="$_code"
  done
done
unset _code _name

declare -A PRIMARY_SERVICES=(
  [MAXMIND]="maxmind.com|geoip.maxmind.com|/geoip/v2.1/city/me"
  [RIPE]="rdap.db.ripe.net|rdap.db.ripe.net|/ip/{ip}"
  [IPINFO_IO]="ipinfo.io|ipinfo.io|/widget/demo/{ip}"
  [IP2LOCATION_IO]="ip2location.io|api.ip2location.io|/?ip={ip}"
  [IFCONFIG_CO]="ifconfig.co|ifconfig.co|/country-iso?ip={ip}|plain"
  [IPREGISTRY]="ipregistry.co|api.ipregistry.co|/{ip}?hostname=true&key=sb69ksjcajfs4c"
  [IPAPI_CO]="ipapi.co|ipapi.co|/{ip}/json"
  [CLOUDFLARE]="cloudflare.com|www.cloudflare.com|/cdn-cgi/trace"
  [IPLOCATION_COM]="iplocation.com|iplocation.com"
  [COUNTRY_IS]="country.is|api.country.is|/{ip}"
  [GEOAPIFY_COM]="geoapify.com|api.geoapify.com|/v1/ipinfo?&ip={ip}&apiKey=b8568cb9afc64fad861a69edbddb2658"
  [GEOJS_IO]="geojs.io|get.geojs.io|/v1/ip/country.json?ip={ip}"
  [IPAPI_IS]="ipapi.is|api.ipapi.is|/?q={ip}"
  [IPBASE_COM]="ipbase.com|api.ipbase.com|/v2/info?ip={ip}"
  [IPQUERY_IO]="ipquery.io|api.ipquery.io|/{ip}"
  [IPWHO_IS]="ipwho.is|ipwho.is|/{ip}"
  [IPAPI_COM]="ip-api.com|demo.ip-api.com|/json/{ip}?fields=countryCode"
  [2IP]="2ip.io|api.2ip.io"
)

PRIMARY_SERVICES_ORDER=(
  "MAXMIND"
  "RIPE"
  "IPINFO_IO"
  "IP2LOCATION_IO"
  "CLOUDFLARE"
  "IFCONFIG_CO"
  "IPREGISTRY"
  "IPAPI_CO"
  "IPLOCATION_COM"
  "COUNTRY_IS"
  "GEOAPIFY_COM"
  "GEOJS_IO"
  "IPAPI_IS"
  "IPBASE_COM"
  "IPQUERY_IO"
  "IPWHO_IS"
  "IPAPI_COM"
  "2IP"
)

declare -A PRIMARY_SERVICES_CUSTOM_HANDLERS=(
  [CLOUDFLARE]="lookup_cloudflare"
  [IPLOCATION_COM]="lookup_iplocation_com"
  [2IP]="lookup_2ip"
)

declare -A SERVICE_HEADERS=(
  [IPREGISTRY]="Origin: https://ipregistry.co"
  [MAXMIND]="Referer: https://www.maxmind.com"
  [IPAPI_COM]="Origin: https://ip-api.com"
)

declare -A CUSTOM_SERVICES=(
  [GOOGLE]="Google"
  [GOOGLE_SEARCH_CAPTCHA]="Google Search Captcha"
  [YOUTUBE]="YouTube"
  [YOUTUBE_PREMIUM]="YouTube Premium"
  [YOUTUBE_MUSIC]="YouTube Music"
  [TWITCH]="Twitch"
  [CHATGPT]="ChatGPT"
  [CHATGPT_ACCESS]="ChatGPT Access"
  [CLAUDE_ACCESS]="Claude Access"
  [GEMINI]="Gemini"
  [GEMINI_ACCESS]="Gemini Access"
  [COPILOT]="Copilot"
  [COPILOT_ACCESS]="Copilot Access"
  [GROK_ACCESS]="Grok Access"
  [NETFLIX]="Netflix"
  [NETFLIX_CATALOG]="Netflix Catalog"
  [DISNEY_PLUS]="Disney+"
  [SPOTIFY]="Spotify"
  [SPOTIFY_SIGNUP]="Spotify Signup"
  [DEEZER]="Deezer"
  [REDDIT]="Reddit"
  [REDDIT_GUEST_ACCESS]="Reddit (Guest Access)"
  [AMAZON_PRIME]="Amazon Prime"
  [APPLE]="Apple"
  [STEAM]="Steam"
  [PLAYSTATION]="PlayStation"
  [TIKTOK]="TikTok"
  [OOKLA_SPEEDTEST]="Ookla Speedtest"
  [JETBRAINS]="JetBrains"
  [BING]="Microsoft (Bing)"
  [MICROSOFT]="Microsoft (account)"
  [PATREON]="Patreon"
  [SNYK]="Snyk"
  [SWAGGER]="Swagger"
  [GRAYLOG]="Graylog"
  [REDIS_IO]="Redis"
  [NOTION]="Notion"
  [DELL]="Dell"
)

# Popular services in blocks: "Title|SERVICE SERVICE ...". The order of checks and of the table
# comes from here, the titles are printed above each block
CUSTOM_SECTIONS=(
  "Google and YouTube|GOOGLE GOOGLE_SEARCH_CAPTCHA YOUTUBE YOUTUBE_PREMIUM YOUTUBE_MUSIC"
  "AI assistants|CHATGPT CHATGPT_ACCESS CLAUDE_ACCESS GEMINI GEMINI_ACCESS COPILOT COPILOT_ACCESS GROK_ACCESS"
  "Video|NETFLIX NETFLIX_CATALOG DISNEY_PLUS AMAZON_PRIME TWITCH TIKTOK"
  "Music|SPOTIFY SPOTIFY_SIGNUP DEEZER"
  "Social|REDDIT REDDIT_GUEST_ACCESS"
  "Closed to Russia|PATREON SNYK SWAGGER GRAYLOG REDIS_IO NOTION DELL"
  "Other|APPLE STEAM PLAYSTATION OOKLA_SPEEDTEST JETBRAINS BING MICROSOFT"
)

CUSTOM_SERVICES_ORDER=()
declare -A CUSTOM_SECTION_OF=() # display name -> block title
for _section in "${CUSTOM_SECTIONS[@]}"; do
  for _service in ${_section#*|}; do
    CUSTOM_SERVICES_ORDER+=("$_service")
    CUSTOM_SECTION_OF["${CUSTOM_SERVICES[$_service]}"]="${_section%%|*}"
  done
done
unset _section _service

declare -A CUSTOM_SERVICES_HANDLERS=(
  [GOOGLE]="lookup_google"
  [GOOGLE_SEARCH_CAPTCHA]="lookup_google_search_captcha"
  [YOUTUBE]="lookup_youtube"
  [YOUTUBE_PREMIUM]="lookup_youtube_premium"
  [YOUTUBE_MUSIC]="lookup_youtube_music"
  [TWITCH]="lookup_twitch"
  [CHATGPT]="lookup_chatgpt"
  [CHATGPT_ACCESS]="lookup_chatgpt_access"
  [CLAUDE_ACCESS]="lookup_claude_access"
  [GEMINI]="lookup_gemini"
  [GEMINI_ACCESS]="lookup_gemini_access"
  [COPILOT]="lookup_copilot"
  [COPILOT_ACCESS]="lookup_copilot_access"
  [GROK_ACCESS]="lookup_grok_access"
  [NETFLIX]="lookup_netflix"
  [NETFLIX_CATALOG]="lookup_netflix_catalog"
  [DISNEY_PLUS]="lookup_disney_plus"
  [SPOTIFY]="lookup_spotify"
  [SPOTIFY_SIGNUP]="lookup_spotify_signup"
  [DEEZER]="lookup_deezer"
  [REDDIT]="lookup_reddit"
  [REDDIT_GUEST_ACCESS]="lookup_reddit_guest_access"
  [AMAZON_PRIME]="lookup_amazon_prime"
  [APPLE]="lookup_apple"
  [STEAM]="lookup_steam"
  [PLAYSTATION]="lookup_playstation"
  [TIKTOK]="lookup_tiktok"
  [YOUTUBE_CDN]="lookup_youtube_cdn"
  [NETFLIX_CDN]="lookup_netflix_cdn"
  [OOKLA_SPEEDTEST]="lookup_ookla_speedtest"
  [JETBRAINS]="lookup_jetbrains"
  [BING]="lookup_bing"
  [MICROSOFT]="lookup_microsoft"
  [PATREON]="lookup_patreon"
  [SNYK]="lookup_snyk"
  [SWAGGER]="lookup_swagger"
  [GRAYLOG]="lookup_graylog"
  [REDIS_IO]="lookup_redis_io"
  [NOTION]="lookup_notion"
  [DELL]="lookup_dell"
  [SCAMALYTICS]="lookup_scamalytics"
  [CLOUDFLARE_CDN]="lookup_cloudflare_cdn"
  [IPINFO_NETWORK]="lookup_ipinfo_network"
  [IPAPI_HOSTING]="lookup_ipapi_hosting"
  [PROXYCHECK]="lookup_proxycheck"
  [DNS_RESOLVER]="lookup_dns_resolver"
)

declare -A CDN_SERVICES=(
  [YOUTUBE_CDN]="YouTube CDN"
  [CLOUDFLARE_CDN]="Cloudflare CDN"
  [NETFLIX_CDN]="Netflix CDN"
)

CDN_SERVICES_ORDER=(
  "YOUTUBE_CDN"
  "CLOUDFLARE_CDN"
  "NETFLIX_CDN"
)

# How the IP itself is seen: hosting, VPN or proxy flags and the DNS resolver in use
declare -A NETWORK_SERVICES=(
  [IPINFO_NETWORK]="Network (ipinfo)"
  [IPAPI_HOSTING]="Hosting (ip-api)"
  [PROXYCHECK]="VPN/Proxy (proxycheck)"
  [SCAMALYTICS]="Risk (Scamalytics)"
  [DNS_RESOLVER]="DNS resolver"
)

NETWORK_SERVICES_ORDER=(
  "IPINFO_NETWORK"
  "IPAPI_HOSTING"
  "PROXYCHECK"
  "SCAMALYTICS"
  "DNS_RESOLVER"
)

declare -A SERVICE_GROUPS=(
  [primary]="${PRIMARY_SERVICES_ORDER[*]}"
  [custom]="${CUSTOM_SERVICES_ORDER[*]}"
  [cdn]="${CDN_SERVICES_ORDER[*]}"
  [network]="${NETWORK_SERVICES_ORDER[*]}"
)

EXCLUDED_SERVICES=(
  # "IPINFO_IO"
  # "IPREGISTRY"
  "IPAPI_CO" # answers 429 RateLimited to datacenter IPs
)

IDENTITY_SERVICES=(
  "ident.me"
  "ifconfig.me"
  "api64.ipify.org"
  "icanhazip.com"
)

# Services asked about the IPv6 address over IPv4: their API hosts have no IPv6, but they look up
# any address given in the URL (ipinfo.io left this list for ipinfo_widget, which asks v6.ipinfo.io).
# Not ipapi.is: its free tier allows 30 requests a day per IP, then blocks the IP for a day, and a
# second request per run halved that
IPV6_OVER_IPV4_SERVICES=(
  "IPAPI_COM"
  "IPQUERY_IO"
)

color() {
  local color_name="$1"
  local text="$2"
  local code

  case "$color_name" in
    HEADER) code="$COLOR_HEADER" ;;
    SERVICE) code="$COLOR_SERVICE" ;;
    HEART) code="$COLOR_HEART" ;;
    URL) code="$COLOR_URL" ;;
    ASN) code="$COLOR_ASN" ;;
    TABLE_HEADER) code="$COLOR_TABLE_HEADER" ;;
    TABLE_VALUE) code="$COLOR_TABLE_VALUE" ;;
    NULL) code="$COLOR_NULL" ;;
    ERROR) code="$COLOR_ERROR" ;;
    WARN) code="$COLOR_WARN" ;;
    INFO) code="$COLOR_INFO" ;;
    RESET) code="$COLOR_RESET" ;;
    *) code="$color_name" ;;
  esac

  printf "\033[%sm%s\033[0m" "$code" "$text"
}

bold() {
  local text="$1"
  printf "\033[1m%s\033[0m" "$text"
}

get_timestamp() {
  local format="$1"
  date +"$format"
}

log() {
  local log_level="$1"
  local message="${*:2}"
  local timestamp

  if [[ "$VERBOSE" == true ]]; then
    local color_code

    timestamp=$(get_timestamp "%d.%m.%Y %H:%M:%S")

    case "$log_level" in
      "$LOG_ERROR") color_code=ERROR ;;
      "$LOG_WARN") color_code=WARN ;;
      "$LOG_INFO") color_code=INFO ;;
      *) color_code=RESET ;;
    esac

    printf "[%s] [%s]: %s\n" "$timestamp" "$(color $color_code "$log_level")" "$message" >&2
  fi
}

error_exit() {
  local message="$1"
  local exit_code="${2:-1}"
  printf "%s %s\n" "$(color ERROR '[ERROR]')" "$(color TABLE_HEADER "$message")" >&2
  # To stderr: with -j the output must stay JSON or nothing
  display_help >&2
  exit "$exit_code"
}

# A failure at run time: the message without the help
fatal() {
  printf "%s %s\n" "$(color ERROR '[ERROR]')" "$(color TABLE_HEADER "$1")" >&2
  exit 1
}

display_help() {
  cat <<EOF

Usage: ipregion.sh [OPTIONS]

IPRegion — determines your IP geolocation using various GeoIP services and popular websites

Options:
  -h, --help           Show this help message and exit
  -v, --verbose        Enable verbose logging
  -j, --json           Output results in JSON format
  -g, --group GROUP    Run only one group: 'primary', 'custom', 'cdn', 'network', or 'all' (default: all)
  -t, --timeout SEC    Set curl request timeout in seconds (default: $CURL_TIMEOUT)
  -4, --ipv4           Test only IPv4
  -6, --ipv6           Test only IPv6
  -p, --proxy ADDR     Use SOCKS5 proxy (format: host:port)
  -i, --interface IF   Use specified network interface (e.g. eth1)
  -P, --parallel N     Check N services at a time (default: $PARALLEL_JOBS, 1 = one by one)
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

EOF
}

is_installed() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1
}

check_missing_dependencies() {
  local missing_pkgs=()
  local cmd

  for pkg in "${DEPENDENCIES[@]}"; do
    cmd="${DEPENDENCY_COMMANDS[$pkg]:-$pkg}"
    if ! is_installed "$cmd"; then
      missing_pkgs+=("$pkg")
    fi
  done

  echo "${missing_pkgs[@]}"
}

prompt_for_installation() {
  local command="$1"
  local missing_pkgs=("${@:2}")
  local answer

  # stderr: with -j stdout must stay JSON or nothing
  echo "Missing dependencies: ${missing_pkgs[*]}" >&2
  echo "Will run: $command" >&2
  read -r -p "Install now? [y/N]: " answer

  case "${answer,,}" in
    y | yes)
      return 0
      ;;
    *)
      echo "Nothing installed. To install manually: $command" >&2
      exit 1
      ;;
  esac
}

# Package names to install for the missing dependencies
resolve_packages() {
  local pkg_manager="$1"
  local pkg
  shift

  for pkg in "$@"; do
    if [[ "$pkg_manager" == "apt" && "$pkg" == "util-linux" ]]; then
      # util-linux is always installed on Debian/Ubuntu, column comes from
      # bsdextrautils (Debian 11+, Ubuntu 21.04+) or bsdmainutils on older releases
      if apt-cache show bsdextrautils >/dev/null 2>&1; then
        echo "bsdextrautils"
      else
        echo "bsdmainutils"
      fi
    else
      echo "$pkg"
    fi
  done
}

# The same commands install_with_package_manager runs, shown before asking
describe_install_command() {
  local pkg_manager="$1"
  local packages="${*:2}"
  local sudo_prefix=""

  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    sudo_prefix="sudo "
  fi

  case "$pkg_manager" in
    apt) echo "${sudo_prefix}apt update && ${sudo_prefix}apt install -y $packages" ;;
    pacman) echo "${sudo_prefix}pacman -S --needed --noconfirm $packages" ;;
    dnf) echo "${sudo_prefix}dnf install -y $packages" ;;
    termux) echo "apt update && apt install -y $packages" ;;
  esac
}

get_package_manager() {
  # Check if the script is running in Termux
  if [[ -d /data/data/com.termux ]]; then
    echo "termux"
    return
  fi

  if [[ -f /etc/os-release ]]; then
    . /etc/os-release
    case "$ID" in
      debian | ubuntu)
        echo "apt"
        ;;
      arch)
        echo "pacman"
        ;;
      fedora)
        echo "dnf"
        ;;
      *)
        error_exit "Unknown distribution: $ID. Please install dependencies manually."
        ;;
    esac
  else
    error_exit "File /etc/os-release not found, unable to determine distribution. Please install dependencies manually."
  fi
}

install_with_package_manager() {
  local pkg_manager="$1"
  local packages=("${@:2}")
  local use_sudo=""

  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    use_sudo="sudo"
    log "$LOG_INFO" "Running as non-root user, using sudo"
  fi

  case "$pkg_manager" in
    *apt)
      # NEEDRESTART_MODE is left at its default so services are never restarted silently
      $use_sudo "$pkg_manager" update
      $use_sudo "$pkg_manager" install -y "${packages[@]}"
      ;;
    *pacman)
      # No -y: refreshing the database without -u is a partial upgrade
      if ! $use_sudo "$pkg_manager" -S --needed --noconfirm "${packages[@]}"; then
        error_exit "pacman could not install ${packages[*]}. Run 'pacman -Syu' first, then start the script again."
      fi
      ;;
    *dnf)
      $use_sudo "$pkg_manager" install -y "${packages[@]}"
      ;;
    termux)
      apt update
      apt install -y "${packages[@]}"
      ;;
    *)
      error_exit "Unknown package manager: $pkg_manager"
      ;;
  esac
}

install_dependencies() {
  local missing_packages packages
  local pkg_manager command

  log "$LOG_INFO" "Checking for dependencies"
  read -r -a missing_packages <<<"$(check_missing_dependencies)"

  if [[ ${#missing_packages[@]} -eq 0 ]]; then
    log "$LOG_INFO" "All dependencies are installed"
    return 0
  fi

  pkg_manager=$(get_package_manager) || exit 1
  log "$LOG_INFO" "Detected package manager: $pkg_manager"

  read -r -a packages <<<"$(resolve_packages "$pkg_manager" "${missing_packages[@]}" | tr '\n' ' ')"
  command=$(describe_install_command "$pkg_manager" "${packages[@]}")

  # Without a terminal (ssh host 'bash -s', cron) the redirect fails and the prompt
  # never runs: stop instead of installing packages unasked
  if ! prompt_for_installation "$command" "${missing_packages[@]}" </dev/tty; then
    error_exit "Missing dependencies: ${missing_packages[*]}. No terminal to ask, install them manually: $command"
  fi

  log "$LOG_INFO" "Installing missing dependencies"
  install_with_package_manager "$pkg_manager" "${packages[@]}"
}

is_valid_json() {
  local json="$1"
  jq -e . >/dev/null 2>&1 <<<"$json"
}

# An HTML page or JSON of another shape must not print "jq: parse error" in the middle of the table
process_json() {
  local json="$1"
  local jq_filter="$2"
  jq -r "$jq_filter" <<<"$json" 2>/dev/null
}

format_value() {
  local value="$1"
  local not_available="$2"

  if [[ "$value" == "$not_available" ]]; then
    color NULL "$value"
  else
    bold "$value"
  fi
}

print_value_or_colored() {
  local value="$1"
  local color_name="$2"

  if [[ "$JSON_OUTPUT" == true ]]; then
    echo "$value"
    return
  fi

  color "$color_name" "$value"
}

is_ipv4() {
  [[ "$1" =~ ^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$ ]]
}

# Hex groups and colons, at least two colons (an embedded IPv4 tail is not used by the lookups)
is_ipv6() {
  [[ "$1" =~ ^[0-9A-Fa-f:]{2,39}$ && "$1" == *:*:* ]]
}

mask_ipv4() {
  local ip="$1"
  echo "${ip%.*.*}.*.*"
}

# The first three groups: "2001:db8:abcd:1::5" -> "2001:db8:abcd::", "2001:db8::1" -> "2001:db8:0::".
# Plain bash: the old awk loop never ended on a string with fewer than 8 groups and no "0" group
mask_ipv6() {
  local ip="$1" head
  local -a groups=()

  head="${ip%%::*}"
  IFS=: read -r -a groups <<<"$head"
  printf '%s:%s:%s::\n' "${groups[0]:-0}" "${groups[1]:-0}" "${groups[2]:-0}"
}

parse_arguments() {
  while [[ $# -gt 0 ]]; do
    case $1 in
      -h | --help)
        display_help
        exit 0
        ;;
      -v | --verbose)
        VERBOSE=true
        shift
        ;;
      -j | --json)
        JSON_OUTPUT=true
        shift
        ;;
      -g | --group)
        require_option_value "$@"
        case "$2" in
          all | primary | custom | cdn | network) GROUPS_TO_SHOW="$2" ;;
          *) error_exit "Unknown group: $2. Use primary, custom, cdn, network or all" ;;
        esac
        shift 2
        ;;
      -t | --timeout)
        require_option_value "$@"
        # 0 would turn every timeout off
        if [[ "$2" =~ ^[1-9][0-9]*$ ]]; then
          CURL_TIMEOUT="$2"
        else
          error_exit "Invalid timeout value: $2. Timeout must be a positive integer"
        fi
        shift 2
        ;;
      -4 | --ipv4)
        IPV4_ONLY=true
        shift
        ;;
      -6 | --ipv6)
        if ! check_ip_support 6; then
          error_exit "IPv6 is not supported on this system"
        fi

        IPV6_ONLY=true
        shift
        ;;
      -p | --proxy)
        require_option_value "$@"
        PROXY_ADDR="$2"
        log "$LOG_INFO" "Using SOCKS5 proxy: $PROXY_ADDR"
        shift 2
        ;;
      -i | --interface)
        require_option_value "$@"
        INTERFACE_NAME="$2"
        log "$LOG_INFO" "Using interface: $INTERFACE_NAME"
        shift 2
        ;;
      -P | --parallel)
        require_option_value "$@"
        if [[ "$2" =~ ^[1-9][0-9]*$ ]]; then
          PARALLEL_JOBS="$2"
        else
          error_exit "Invalid parallel value: $2. It must be a positive integer"
        fi
        shift 2
        ;;
      --no-update-check)
        UPDATE_CHECK=false
        shift
        ;;
      *)
        error_exit "Unknown option: $1"
        ;;
    esac
  done

  # Together they would leave nothing to check
  if [[ "$IPV4_ONLY" == true && "$IPV6_ONLY" == true ]]; then
    error_exit "Options -4 and -6 cannot be used together"
  fi
}

# An option that takes a value: the value must be there and must not be the next option
# ("-g" alone used to loop forever: shift 2 does nothing when one argument is left)
require_option_value() {
  if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
    error_exit "Option $1 needs a value"
  fi
}

check_ip_support() {
  local version="$1"
  log "$LOG_INFO" "Checking for IPv${version} support"

  # Slim images have no ip (iproute2): then the external address lookups decide
  if ! command -v ip >/dev/null 2>&1; then
    log "$LOG_WARN" "No ip command: IPv${version} support is checked by the address lookups"
    return 0
  fi

  if ip "-${version}" addr show scope global 2>/dev/null | grep -q "inet${version//4/ }"; then
    log "$LOG_INFO" "IPv${version} is supported"
    return 0
  fi

  log "$LOG_WARN" "IPv${version} is not supported on this system"
  return 1
}

get_external_ip() {
  local ip
  local counts
  declare -A counts

  if [[ "$IPV4_ONLY" == true ]] || [[ "$IPV6_ONLY" != true ]]; then
    log "$LOG_INFO" "Checking external IPv4 addresses"
    for service in "${IDENTITY_SERVICES[@]}"; do
      ip="$(make_request GET "https://$service" --ip-version 4 2>/dev/null)"
      ip="${ip//[[:space:]]/}"
      # An error page or anything else is not an address: it would end up in URLs and in the header
      if is_ipv4 "$ip"; then
        counts[$ip]=$(( ${counts[$ip]:-0} + 1 ))
        log "$LOG_INFO" "[$service] IPv4: $ip"
      elif [[ -n "$ip" ]]; then
        log "$LOG_WARN" "[$service] answered something that is not an IPv4 address"
      fi
    done

    EXTERNAL_IPV4=""
    for ip in "${!counts[@]}"; do
      if [[ ${counts[$ip]} -ge 2 ]]; then
        EXTERNAL_IPV4="$ip"
        log "$LOG_INFO" "Confirmed external IPv4: $EXTERNAL_IPV4"
        break
      fi
    done

    # Fallback, если совпадений нет
    if [[ -z "$EXTERNAL_IPV4" ]]; then
      for ip in "${!counts[@]}"; do
        EXTERNAL_IPV4="$ip"
        log "$LOG_INFO" "Fallback external IPv4: $EXTERNAL_IPV4"
        break
      done
    fi
  fi

  unset counts
  declare -A counts
  if [[ "$IPV6_ONLY" == true ]] || { [[ "$IPV6_SUPPORTED" -eq 0 ]] && [[ "$IPV4_ONLY" != true ]]; }; then
    log "$LOG_INFO" "Checking external IPv6 addresses"
    for service in "${IDENTITY_SERVICES[@]}"; do
      ip="$(make_request GET "https://$service" --ip-version 6 2>/dev/null)"
      ip="${ip//[[:space:]]/}"
      if is_ipv6 "$ip"; then
        counts[$ip]=$(( ${counts[$ip]:-0} + 1 ))
        log "$LOG_INFO" "[$service] IPv6: $ip"
      elif [[ -n "$ip" ]]; then
        log "$LOG_WARN" "[$service] answered something that is not an IPv6 address"
      fi
    done

    EXTERNAL_IPV6=""
    for ip in "${!counts[@]}"; do
      if [[ ${counts[$ip]} -ge 2 ]]; then
        EXTERNAL_IPV6="$ip"
        log "$LOG_INFO" "Confirmed external IPv6: $EXTERNAL_IPV6"
        break
      fi
    done

    if [[ -z "$EXTERNAL_IPV6" ]]; then
      for ip in "${!counts[@]}"; do
        EXTERNAL_IPV6="$ip"
        log "$LOG_INFO" "Fallback external IPv6: $EXTERNAL_IPV6"
        break
      done
    fi
  fi
}

# ASN from the ipinfo.io answer that the ipinfo.io and "Network (ipinfo)" rows use anyway:
# ipinfo_widget caches it, so this adds no request and no third party (it used to come from
# ipinfo.check.place, the IPQuality author's server, with geoip.oxl.app as a fallback)
get_asn() {
  local ip_version=4 response

  if [[ -z "$EXTERNAL_IPV4" || "$IPV6_ONLY" == true ]]; then
    ip_version=6
  fi

  log "$LOG_INFO" "Getting ASN info from ipinfo.io (IPv$ip_version)"

  response=$(ipinfo_widget "$ip_version")
  asn=""
  asn_name=""

  if is_valid_json "$response"; then
    asn=$(process_json "$response" '.data.asn.asn // empty')
    asn=${asn#AS}
    # Printed in the header: only digits, and the name without control characters
    asn=${asn//[^0-9]/}
    asn_name=$(sanitize_value "$(process_json "$response" '.data.asn.name // empty')")
  fi

  log "$LOG_INFO" "ASN info: ${asn:+AS$asn} $asn_name"
}

get_iata_location() {
  local iata_code="$1"
  local url="https://www.air-port-codes.com/api/v1/single"
  local payload="iata=$iata_code"
  local apc_auth="96dc04b3fb"
  local referer="https://www.air-port-codes.com/"
  local response

  response=$(make_request POST "$url" \
    --header "APC-Auth: $apc_auth" \
    --header "Referer: $referer" \
    --data "$payload" \
    --ip-version 4)

  # An unknown code gets {"status":false,"airport":null}: nothing instead of "null"
  process_json "$response" ".airport.country.iso // empty"
}

is_ipv6_over_ipv4_service() {
  local service="$1"
  for s in "${IPV6_OVER_IPV4_SERVICES[@]}"; do
    [[ "$s" == "$service" ]] && return 0
  done
  return 1
}

spinner_start() {
  local delay=0.1
  # shellcheck disable=SC1003
  local spinstr='|/-\\'
  local current_service

  spinner_running=true

  (
    while $spinner_running; do
      for ((i = 0; i < ${#spinstr}; i++)); do
        current_service=""

        if [[ -f "$SPINNER_SERVICE_FILE" ]]; then
          current_service="$(cat "$SPINNER_SERVICE_FILE")"
        fi

        printf "\r\033[K%s %s %s" \
          "$(color HEADER "${spinstr:$i:1}")" \
          "$(color HEADER "Checking:")" \
          "$(color SERVICE "$current_service")"

        sleep $delay
      done
    done
  ) &

  spinner_pid=$!
}

spinner_stop() {
  spinner_running=false

  if [[ -n "$spinner_pid" ]]; then
    kill "$spinner_pid" 2>/dev/null
    wait "$spinner_pid" 2>/dev/null
    spinner_pid=""
    printf "\\r%*s\\r" 40 " "
  fi

  if [[ -f "$SPINNER_SERVICE_FILE" ]]; then
    rm -f "$SPINNER_SERVICE_FILE"
    unset SPINNER_SERVICE_FILE
  fi
}

make_request() {
  local method="$1"
  local url="$2"
  shift 2
  local ip_version user_agent json data headers response_with_code response http_code
  local curl_args=(
    --silent --compressed
    --retry-connrefused --retry-all-errors
    --retry "$CURL_RETRIES"
    --connect-timeout "$CURL_TIMEOUT"
    --max-time "$CURL_TIMEOUT"
    -w '\n%{http_code}'
  )

  if [[ "$method" == "HEAD" ]]; then
    curl_args+=(--head)
  else
    curl_args+=(--request "$method")
  fi

  # --with-status: print the body and the HTTP code on the last line, 403/429 included
  # --system-dns: resolve with the system (or proxy) resolver, not with the DoH one
  local with_status=false
  local system_dns=false
  local doh_args=()

  while (($#)); do
    case "$1" in
      --ip-version)
        ip_version="$2"
        shift 2
        ;;
      --follow)
        curl_args+=(--location)
        shift
        ;;
      --with-status)
        with_status=true
        shift
        ;;
      --system-dns)
        system_dns=true
        shift
        ;;
      --user-agent)
        user_agent="$2"
        shift 2
        ;;
      --header)
        headers+=("$2")
        shift 2
        ;;
      --json)
        json="$2"
        shift 2
        ;;
      --data)
        data="$2"
        shift 2
        ;;
    esac
  done

  if [[ "$ip_version" == "4" ]]; then
    curl_args+=(-4)
  elif [[ "$ip_version" == "6" ]]; then
    curl_args+=(-6)
  fi

  for h in "${headers[@]}"; do
    curl_args+=(-H "$h")
  done

  if [[ -n "$user_agent" ]]; then
    curl_args+=(-A "$user_agent")
  fi

  if [[ -n "$json" ]]; then
    curl_args+=(--data "$json")
    curl_args+=(-H 'Content-Type: application/json')
  fi

  if [[ -n "$data" ]]; then
    curl_args+=(--data "$data")
    curl_args+=(-H 'Content-Type: application/x-www-form-urlencoded')
  fi

  # socks5h: hostnames are resolved by the proxy, so DNS does not leak past it
  if [[ -n "$PROXY_ADDR" ]]; then
    curl_args+=(--proxy "socks5h://$PROXY_ADDR")
  fi

  if [[ -n "$INTERFACE_NAME" ]]; then
    curl_args+=(--interface "$INTERFACE_NAME")
  fi

  curl_args+=("$url")

  if [[ "$system_dns" != true ]]; then
    doh_args=("${SELECTED_DOH_ARGS[@]}")
  fi

  response_with_code=$(timeout "$CURL_TIMEOUT"s curl "${curl_args[@]}" "${doh_args[@]}")
  local exit_status=$?

  http_code=$(tail -n1 <<<"$response_with_code")

  # run_lookup reads this log to explain an empty result (Blocked, RateLimited, Timeout)
  if [[ -n "${STATUS_LOG:-}" ]]; then
    if [[ $exit_status -eq 124 || $exit_status -eq 28 ]]; then
      echo "timeout" >>"$STATUS_LOG"
    else
      echo "$http_code" >>"$STATUS_LOG"
    fi
  fi

  if [[ $exit_status -eq 124 ]]; then
    echo ""
    return 0
  fi

  if [[ "$with_status" == true ]]; then
    echo "$response_with_code"
    return 0
  fi

  response=$(sed '$d' <<<"$response_with_code")

  if [[ "$http_code" == "403" || "$http_code" == "429" ]]; then
    echo ""
    return 0
  fi

  echo "$response"
}

service_build_request() {
  local service="$1" ip="$2" ip_version="$3"
  local cfg="${PRIMARY_SERVICES[$service]}"
  local display_name domain url_template url headers_str response_format

  IFS='|' read -r display_name domain url_template response_format <<<"$cfg"

  if [[ -z "$display_name" ]]; then
    display_name="$service"
  fi

  url="https://$domain${url_template//\{ip\}/$ip}"

  if [[ -n "${SERVICE_HEADERS[$service]}" ]]; then
    headers_str="${SERVICE_HEADERS[$service]}"
  fi

  printf "%s\n%s\n%s\n%s" "$display_name" "$url" "${response_format:-json}" "$headers_str"
}

probe_service() {
  local service="$1"
  local ip_version="$2"
  local ip="$3"
  local built display_name url response_format headers_line request_params response

  mapfile -t built < <(service_build_request "$service" "$ip" "$ip_version")
  display_name="${built[0]}"
  url="${built[1]}"
  response_format="${built[2]}"
  headers_line="${built[3]}"

  if [[ -n "$headers_line" ]]; then
    IFS='||' read -ra hs <<<"$headers_line"
    for h in "${hs[@]}"; do
      if [[ -n "$h" ]]; then
        request_params+=(--header "$h")
      fi
    done
  fi

  if [[ "$service" == "IPINFO_IO" ]]; then
    # One answer shared with the "Network (ipinfo)" row: ipinfo.io rate-limits repeated requests
    response=$(ipinfo_widget "$ip_version")
  else
    if [[ "$ip_version" == "6" ]] && is_ipv6_over_ipv4_service "$service"; then
      ip_version="4"
    fi

    response=$(make_request GET "$url" "${request_params[@]}" --ip-version "$ip_version")
  fi

  process_response "$service" "$response" "$display_name" "$response_format"
}

process_response() {
  local service="$1"
  local response="$2"
  local display_name="$3"
  local response_format="${4:-json}"
  local jq_filter

  if [[ -z "$response" || "$response" == *"<html"* ]]; then
    echo "N/A"
    return
  fi

  if [[ "$response_format" == "plain" ]]; then
    response=$(tr -d '\r\n ' <<<"$response")
    # A bare country code; "upstream connect error" or "404 page not found" are not
    if [[ "$response" =~ ^[A-Z]{2}$ ]]; then
      echo "$response"
    else
      echo "N/A"
    fi
    return
  fi

  if ! is_valid_json "$response"; then
    log "$LOG_ERROR" "Invalid JSON response from $display_name: $response"
    return 1
  fi

  case "$service" in
    MAXMIND)
      jq_filter='.country.iso_code'
      ;;
    RIPE)
      jq_filter='.country'
      ;;
    IP2LOCATION_IO)
      jq_filter='.country_code'
      ;;
    IPINFO_IO)
      jq_filter='.data.country'
      ;;
    IPREGISTRY)
      jq_filter='.location.country.code'
      ;;
    IPAPI_CO)
      jq_filter='.country'
      ;;
    COUNTRY_IS)
      jq_filter='.country'
      ;;
    GEOAPIFY_COM)
      jq_filter='.country.iso_code'
      ;;
    GEOJS_IO)
      jq_filter='.[0].country'
      ;;
    IPAPI_IS)
      # The free tier now returns only the country name ("The Netherlands")
      jq_filter='.location.country_code // .country'
      ;;
    IPBASE_COM)
      jq_filter='.data.location.country.alpha2'
      ;;
    IPQUERY_IO)
      jq_filter='.location.country_code'
      ;;
    IPWHO_IS)
      jq_filter='.country_code'
      ;;
    IPAPI_COM)
      jq_filter='.countryCode'
      ;;
    *)
      echo "$response"
      ;;
  esac

  local value
  value=$(process_json "$response" "$jq_filter")

  if [[ "$service" == "IPAPI_IS" && ${#value} -gt 2 && "$value" != "null" ]]; then
    value=$(country_code_by_name "$value")
  fi

  echo "$value"
}

country_code_by_name() {
  [[ -n "$1" ]] || return
  normalize_country_name "$1"
  [[ -n "$REPLY" ]] && echo "${COUNTRY_BY_NAME[$REPLY]:-}"
}

set_spinner_text() {
  if [[ -n "${SPINNER_SERVICE_FILE:-}" ]]; then
    echo "$1" >"$SPINNER_SERVICE_FILE"
  fi
}

# Runs one lookup with its own status log. An empty result is replaced by the reason
# taken from the HTTP statuses of its requests: Blocked (403), RateLimited (429), Timeout
run_lookup() {
  local log result reason color_name

  log=$(mktemp "$WORK_DIR/status.XXXXXX")
  result=$(STATUS_LOG="$log" "$@")

  if [[ -z "$result" || "$result" == "null" || "$result" == "N/A" ]]; then
    if grep -qx "429" "$log"; then
      reason="RateLimited"
      color_name="NULL"
    elif grep -qx "403" "$log"; then
      reason="Blocked"
      color_name="HEART"
    elif grep -qx "timeout" "$log"; then
      reason="Timeout"
      color_name="NULL"
    fi

    if [[ -n "$reason" ]]; then
      result=$(print_value_or_colored "$reason" "$color_name")
    else
      # "null" and "N/A" become an empty cell: N/A in the table, null in JSON
      result=""
    fi
  fi

  rm -f "$log"
  echo "$result"
}

# True when this service should also be checked over IPv6
ipv6_check_enabled() {
  [[ "$IPV4_ONLY" != true && "$IPV6_SUPPORTED" -eq 0 && -n "$EXTERNAL_IPV6" ]]
}

process_service() {
  local service="$1"
  local service_config="${PRIMARY_SERVICES[$service]}"
  local display_name domain url_template response_format ipv4_result ipv6_result handler_func

  IFS='|' read -r display_name domain url_template response_format <<<"$service_config"

  if [[ -z "$display_name" ]]; then
    display_name="$service"
  fi

  set_spinner_text "$display_name"

  if [[ -n "${PRIMARY_SERVICES_CUSTOM_HANDLERS[$service]}" ]]; then
    handler_func="${PRIMARY_SERVICES_CUSTOM_HANDLERS[$service]}"

    if [[ "$IPV6_ONLY" != true ]]; then
      log "$LOG_INFO" "Checking $display_name via IPv4 (custom handler)"
      ipv4_result=$(run_lookup "$handler_func" 4)
    fi

    if ipv6_check_enabled; then
      log "$LOG_INFO" "Checking $display_name via IPv6 (custom handler)"
      ipv6_result=$(run_lookup "$handler_func" 6)
    fi
  else
    if [[ "$IPV6_ONLY" != true && -n "$EXTERNAL_IPV4" ]]; then
      log "$LOG_INFO" "Checking $display_name via IPv4"
      ipv4_result=$(run_lookup probe_service "$service" 4 "$EXTERNAL_IPV4")
    fi

    if ipv6_check_enabled; then
      if is_ipv6_over_ipv4_service "$service"; then
        log "$LOG_INFO" "Checking $display_name (IPv6 address, IPv4 transport)"
      else
        log "$LOG_INFO" "Checking $display_name via IPv6"
      fi
      ipv6_result=$(run_lookup probe_service "$service" 6 "$EXTERNAL_IPV6")
    fi
  fi

  add_result "primary" "$display_name" "${ipv4_result#null}" "${ipv6_result#null}"
}

# Popular services (group "custom") and CDN checks: a handler per service
process_custom_service() {
  local group="$1"
  local service="$2"
  local ipv4_result ipv6_result display_name handler_func="${CUSTOM_SERVICES_HANDLERS[$service]}"

  case "$group" in
    cdn) display_name="${CDN_SERVICES[$service]:-$service}" ;;
    network) display_name="${NETWORK_SERVICES[$service]:-$service}" ;;
    *) display_name="${CUSTOM_SERVICES[$service]:-$service}" ;;
  esac

  set_spinner_text "$display_name"

  if [[ -z "$handler_func" ]]; then
    log "$LOG_WARN" "Unknown $group service: $service"
    return
  fi

  if [[ "$IPV6_ONLY" != true ]]; then
    log "$LOG_INFO" "Checking $display_name via IPv4"
    ipv4_result=$(run_lookup "$handler_func" 4)
  fi

  if ipv6_check_enabled; then
    log "$LOG_INFO" "Checking $display_name via IPv6"
    ipv6_result=$(run_lookup "$handler_func" 6)
  fi

  add_result "$group" "$display_name" "$ipv4_result" "$ipv6_result"
}

# A value from a remote answer goes to the terminal: tabs become spaces, other control characters
# (\r, BEL, escape sequences that retitle or clear the terminal) go away, but the script's own color
# codes ("\e[...m") stay; "|||" and \x1f would split the stored row
sanitize_value() {
  local value="$1"

  value=${value//$'\n'/}
  value=${value//$'\t'/ }
  value=${value//|||/|}
  # sed, not ${//}: in bash 5.2 an "&" in a ${//} replacement means the matched text. Color codes
  # are parked as \x01, every other control character is removed, then the codes come back
  printf '%s' "$value" | LC_ALL=C sed -E $'s/\xc2[\x80-\x9f]//g; s/\x1b\\[([0-9;]*)m/\x01\\1m/g; s/[\x02-\x1f\x7f]//g; s/\x01([0-9;]*m)/\x1b[\\1/g; s/\x01//g'
}

check_service() {
  local group="$1"
  local service="$2"

  if [[ "$group" == "primary" ]]; then
    process_service "$service"
  else
    process_custom_service "$group" "$service"
  fi
}

# Checks every service of the given groups, PARALLEL_JOBS at a time. In parallel mode
# each job writes its add_result line to its own file; the files are read back in the
# original order, so the table looks the same as with --parallel 1
run_service_groups() {
  local results_dir="$WORK_DIR/results"
  local tasks=() pids=()
  local group service task index running=0 ipv4 ipv6

  for group in "$@"; do
    for service in ${SERVICE_GROUPS[$group]}; do
      if printf "%s\n" "${EXCLUDED_SERVICES[@]}" | grep -Fxq "$service"; then
        log "$LOG_INFO" "Skipping service: $service"
        continue
      fi

      tasks+=("$group $service")
    done
  done

  log "$LOG_INFO" "Checking ${#tasks[@]} services, $PARALLEL_JOBS at a time"

  if ((PARALLEL_JOBS <= 1)); then
    for task in "${tasks[@]}"; do
      read -r group service <<<"$task"
      check_service "$group" "$service"
    done
    return
  fi

  mkdir -p "$results_dir"

  for index in "${!tasks[@]}"; do
    read -r group service <<<"${tasks[$index]}"
    (
      RESULT_OUT="$results_dir/$index"
      check_service "$group" "$service"
    ) &
    pids+=("$!")
    CHECK_PIDS+=("$!")
    running=$((running + 1))

    # Only the check jobs are waited for: the spinner also runs in the background
    if ((running >= PARALLEL_JOBS)); then
      wait -n "${pids[@]}" 2>/dev/null
      running=$((running - 1))
    fi
  done

  wait "${pids[@]}"

  for index in "${!tasks[@]}"; do
    if [[ -f "$results_dir/$index" ]]; then
      IFS=$'\x1f' read -r group service ipv4 ipv6 <"$results_dir/$index"
      add_result "$group" "$service" "$ipv4" "$ipv6"
    fi
  done
}

finalize_json() {
  local t_primary t_custom t_cdn t_network
  local IFS=$'\n'

  if ((${#ARR_PRIMARY[@]} > 0)); then
    t_primary=$(printf '%s\n' "${ARR_PRIMARY[@]//|||/$'\t'}")
  fi

  if ((${#ARR_CUSTOM[@]} > 0)); then
    t_custom=$(printf '%s\n' "${ARR_CUSTOM[@]//|||/$'\t'}")
  fi

  if ((${#ARR_CDN[@]} > 0)); then
    t_cdn=$(printf '%s\n' "${ARR_CDN[@]//|||/$'\t'}")
  fi

  if ((${#ARR_NETWORK[@]} > 0)); then
    t_network=$(printf '%s\n' "${ARR_NETWORK[@]//|||/$'\t'}")
  fi

  RESULT_JSON=$(
    jq -n \
      --rawfile p <(printf "%s" "$t_primary") \
      --rawfile c <(printf "%s" "$t_custom") \
      --rawfile d <(printf "%s" "$t_cdn") \
      --rawfile n <(printf "%s" "$t_network") \
      --arg ipv4 "$EXTERNAL_IPV4" \
      --arg ipv6 "$EXTERNAL_IPV6" \
      --arg version "1" \
      --arg script_version "$SCRIPT_VERSION" \
      --arg latest_version "${LATEST_VERSION:-}" '
        def lines_to_array($raw):
          if ($raw | length) == 0 then [] else
          ($raw | split("\n"))
          | map(select(length > 0))
          | map(
              (split("\t")) as $f
              | {
                  service: $f[0],
                  ipv4: ( ($f[1] // "") | if length>0 then . else null end ),
                  ipv6: ( ($f[2] // "") | if length>0 then . else null end )
                }
            )
          end;

        {
          version: ($version|tonumber),
          script_version: $script_version,
          latest_version: ($latest_version | select(length > 0) // null),
          ipv4: ($ipv4 | select(length > 0) // null),
          ipv6: ($ipv6 | select(length > 0) // null),
          results: {
            primary: lines_to_array($p),
            custom:  lines_to_array($c),
            cdn:     lines_to_array($d),
            network: lines_to_array($n)
          }
        }
      '
  )
}

add_result() {
  local group="$1"
  local service="$2"
  local ipv4="$3"
  local ipv6="$4"

  ipv4=$(sanitize_value "$ipv4")
  ipv6=$(sanitize_value "$ipv6")

  # Parallel jobs hand their result to run_service_groups through a file
  if [[ -n "${RESULT_OUT:-}" ]]; then
    printf '%s\x1f%s\x1f%s\x1f%s\n' "$group" "$service" "$ipv4" "$ipv6" >"$RESULT_OUT"
    return
  fi

  case "$group" in
    primary) ARR_PRIMARY+=("$service|||$ipv4|||$ipv6") ;;
    custom) ARR_CUSTOM+=("$service|||$ipv4|||$ipv6") ;;
    cdn) ARR_CDN+=("$service|||$ipv4|||$ipv6") ;;
    network) ARR_NETWORK+=("$service|||$ipv4|||$ipv6") ;;
  esac
}

# Prints a table cell padded to a visible width; color codes in it take no space on screen
print_cell() {
  local text="$1"
  local width="$2"
  local plain="${text//$'\e'\[+([0-9;])m/}"
  local pad=$((width - ${#plain}))

  ((pad < 1)) && pad=1
  printf "%s%*s" "$text" "$pad" ""
}

declare -A GROUP_TITLES=(
  [primary]="GeoIP databases"
  [cdn]="CDN"
  [network]="IP reputation and DNS"
)

# Prints one group of the table. The first group gets the "Service IPv4 IPv6" header,
# the next ones start after an empty line. Each block has a title (popular services:
# one per CUSTOM_SECTIONS block) and its rows are indented. Fixed-width columns instead
# of tabs: values such as "Originals only" are longer than one tab stop
print_table_group() {
    local group="$1"
    local show_header="${2:-true}"
    local na="N/A"
    local show_ipv4=0
    local show_ipv6=0
    local name_width=26
    local value_width=16
    local section=""
    local row_section

    [[ "$IPV6_ONLY" != true && -n "$EXTERNAL_IPV4" ]] && show_ipv4=1
    [[ "$IPV4_ONLY" != true && -n "$EXTERNAL_IPV6" ]] && show_ipv6=1

    if [[ "$show_header" == true ]]; then
        print_cell "$(color TABLE_HEADER 'Service')" "$name_width"
        [[ $show_ipv4 -eq 1 ]] && print_cell "$(color TABLE_HEADER 'IPv4')" "$value_width"
        [[ $show_ipv6 -eq 1 ]] && print_cell "$(color TABLE_HEADER 'IPv6')" "$value_width"
    fi
    printf "\n"

    jq -r --arg group "$group" '
        (.results // {}) as $r
        | ($r[$group] // [])
        | .[]
        | [ .service, (.ipv4 // "N/A"), (.ipv6 // "N/A") ]
        | @tsv
    ' <<<"$RESULT_JSON" | while IFS=$'\t' read -r s v4 v6; do

        if [[ "$group" == "custom" ]]; then
            row_section="${CUSTOM_SECTION_OF[$s]:-Other}"
        else
            row_section="${GROUP_TITLES[$group]:-}"
        fi

        if [[ "$row_section" != "$section" ]]; then
            # An empty line between the blocks of the popular services
            [[ -n "$section" ]] && printf "\n"
            printf "%s\n" "$(color HEADER "$row_section")"
            section="$row_section"
        fi

        print_cell "  $(color SERVICE "$s")" "$name_width"

        if [[ $show_ipv4 -eq 1 ]]; then
            [[ "$v4" == "null" || -z "$v4" ]] && v4="$na"
            print_cell "$(format_value "$v4" "$na")" "$value_width"
        fi

        if [[ $show_ipv6 -eq 1 ]]; then
            [[ "$v6" == "null" || -z "$v6" ]] && v6="$na"
            print_cell "$(format_value "$v6" "$na")" "$value_width"
        fi

        printf "\n"
    done
}


print_header() {
  local ipv4 ipv6

  ipv4=$(process_json "$RESULT_JSON" ".ipv4")
  ipv6=$(process_json "$RESULT_JSON" ".ipv6")

  printf "%s\n%s\n\n" "$(color URL "ipregion-fixed $SCRIPT_VERSION (fork of Davoyan/ipregion)")" "$(color URL "$SCRIPT_URL")"

  if [[ -n "$EXTERNAL_IPV4" ]]; then
    printf "%s: %s\n" "$(color HEADER 'IPv4')" "$(bold "$(mask_ipv4 "$ipv4")")"
  fi

  if [[ -n "$EXTERNAL_IPV6" ]]; then
    printf "%s: %s\n" "$(color HEADER 'IPv6')" "$(bold "$(mask_ipv6 "$ipv6")")"
  fi

  if [[ -n "$asn" ]]; then
    printf "%s: %s\n\n" "$(color HEADER 'ASN')" "$(bold "AS$asn $asn_name")"
  else
    printf "%s: %s\n\n" "$(color HEADER 'ASN')" "$(color NULL "N/A")"
  fi
}

print_legend() {
  local separator="|||"
  echo
  printf "%s\n\n" "$(color HEADER 'Legend')"

  local stats
  stats=$(jq -r '
    def clean:
      tostring
      | gsub("\u001b\\[[0-9;]*m"; "")
      | select(test("^[A-Z]{2}$")); # only country codes: not Yes/No/Blocked/Timeout/N/A

    def counts(stream):
      [stream | select(. != null) | clean] as $arr
      | reduce ($arr[]) as $c ({}; .[$c] += 1)
      | {total: ($arr | length), counts: .};

    {
      ipv4: counts(
        (.results.primary[].ipv4?, .results.custom[].ipv4?)
      ),
      ipv6: counts(
        (.results.primary[].ipv6?, .results.custom[].ipv6?)
      )
    }
  ' <<<"$RESULT_JSON")

  local codes
  codes=$(jq -r '
    [
      (.ipv4.counts | keys[]?),
      (.ipv6.counts | keys[]?)
    ] | unique[]
  ' <<<"$stats")

  local show_ipv4=true show_ipv6=true
  if [[ "${IPV4_ONLY,,}" == "true" && "${IPV6_ONLY,,}" != "true" ]]; then
    show_ipv6=false
  fi
  if [[ "${IPV6_ONLY,,}" == "true" && "${IPV4_ONLY,,}" != "true" ]]; then
    show_ipv4=false
  fi
  
  if [[ -n "$EXTERNAL_IPV6" ]]; then
    show_ipv6=true
  else
    show_ipv6=false
  fi

  {
    local header_parts=()
    header_parts+=("$(color TABLE_HEADER 'Code')")
    header_parts+=("$(color TABLE_HEADER 'Country')")
    $show_ipv4 && header_parts+=("$(color TABLE_HEADER '% IPv4')")
    $show_ipv6 && header_parts+=("$(color TABLE_HEADER '% IPv6')")

    local header="${header_parts[0]}"
    for ((i=1; i<${#header_parts[@]}; i++)); do
      header+="$separator${header_parts[i]}"
    done
    echo "$header"

    while read -r code; do
      [[ -z "$code" ]] && continue
      local country ipv4_num ipv6_num ipv4_str ipv6_str
      country="${COUNTRY_NAMES[$code]:-Unknown}"

      ipv4_num=$(jq -r --arg c "$code" '
        if (.ipv4.total == 0) then 0
        else ((.ipv4.counts[$c] // 0) / .ipv4.total * 100 | round)
        end
      ' <<<"$stats")

      ipv6_num=$(jq -r --arg c "$code" '
        if (.ipv6.total == 0) then 0
        else ((.ipv6.counts[$c] // 0) / .ipv6.total * 100 | round)
        end
      ' <<<"$stats")

      ipv4_str=""
      ipv6_str=""
      [[ "$ipv4_num" -ne 0 ]] && ipv4_str="${ipv4_num}%"
      [[ "$ipv6_num" -ne 0 ]] && ipv6_str="${ipv6_num}%"

      printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$ipv4_num" "$ipv6_num" "$(color SERVICE "$code")" "$(format_value "$country" "$country")" "$ipv4_str" "$ipv6_str"
    done <<< "$codes" \
      | sort -t$'\t' -k1,1nr -k2,2nr \
      | awk -F $'\t' -v OFS="$separator" \
        "$(
          if $show_ipv4 && $show_ipv6; then
            echo '{print $3,$4,$5,$6}'
          elif $show_ipv4; then
            echo '{print $3,$4,$5}'
          elif $show_ipv6; then
            echo '{print $3,$4,$6}'
          else
            echo '{print $3,$4,$5,$6}'
          fi
        )"

  } | column -t -s "$separator"
}

# Runs in the background while the services are checked: reads SCRIPT_VERSION from the
# first 2 KB of the latest release's script (GitHub redirects the release link, hence --follow).
# Failures are silent, the result goes to a file
start_update_check() {
  if [[ "$UPDATE_CHECK" != true ]]; then
    return
  fi

  (
    make_request GET "$UPDATE_CHECK_URL" --follow --header "Range: bytes=0-2047" \
      | grep -m 1 -oP '^SCRIPT_VERSION="\K[0-9.]+(?=")' >"$WORK_DIR/latest_version"
  ) &
  UPDATE_CHECK_PID=$!
}

# Prints the version found by start_update_check, or nothing
get_latest_version() {
  local latest

  if [[ -z "$UPDATE_CHECK_PID" ]]; then
    return
  fi

  wait "$UPDATE_CHECK_PID" 2>/dev/null
  latest=$(cat "$WORK_DIR/latest_version" 2>/dev/null)

  if [[ "$latest" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "$latest"
  fi
}

# True when version $1 is newer than version $2 (numeric, dot by dot: 2026.10.23.10 > 2026.10.23.9)
version_newer() {
  local a b i
  IFS=. read -ra a <<<"$1"
  IFS=. read -ra b <<<"$2"

  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    if ((10#${a[i]:-0} > 10#${b[i]:-0})); then
      return 0
    fi
    if ((10#${a[i]:-0} < 10#${b[i]:-0})); then
      return 1
    fi
  done

  return 1
}

print_update_notice() {
  local latest="$1"

  if [[ -z "$latest" ]] || ! version_newer "$latest" "$SCRIPT_VERSION"; then
    return
  fi

  printf "\n%s\n" "$(color WARN "A newer version is available: $latest (this one is $SCRIPT_VERSION). Run the latest:")"
  printf "%s\n" "$(color URL "bash <(curl -fsSL $UPDATE_CHECK_URL)")"
}

print_results() {
  # Here, not inside $(get_latest_version): a command substitution is a subshell, which cannot wait
  # for a job of the main shell, so a slow update check was read before it finished
  if [[ -n "$UPDATE_CHECK_PID" ]]; then
    wait "$UPDATE_CHECK_PID" 2>/dev/null
  fi
  LATEST_VERSION=$(get_latest_version)
  finalize_json

  if [[ "$JSON_OUTPUT" == true ]]; then
    echo "$RESULT_JSON" | jq
    return
  fi

  print_header

  case "$GROUPS_TO_SHOW" in
    primary | custom | cdn | network)
      print_table_group "$GROUPS_TO_SHOW"
      ;;
    *)
      print_table_group "custom"
      print_table_group "primary" false
      # CDN and network rows are not countries of the IP: not in the legend
      print_table_group "cdn" false
      print_table_group "network" false
      print_legend
      print_summary
      ;;
  esac

  print_update_notice "$LATEST_VERSION"
}

# Turns the availability rows of the popular services and the network flags into lines
# "kind<TAB>list": works, blocked, unknown, flags
SUMMARY_FILTER='
  def plain: tostring | gsub("\u001b\\[[0-9;]*m"; "");
  def names: {
    "Google Search Captcha": "Google Search", "YouTube Premium": "YouTube Premium",
    "YouTube Music": "YouTube Music", "ChatGPT Access": "ChatGPT", "Claude Access": "Claude",
    "Gemini Access": "Gemini", "Copilot Access": "Copilot", "Grok Access": "Grok", "Netflix Catalog": "Netflix",
    "Disney+": "Disney+", "Spotify Signup": "Spotify", "Reddit": "Reddit", "Amazon Prime": "Prime Video",
    "Patreon": "Patreon", "Snyk": "Snyk", "Swagger": "Swagger", "Graylog": "Graylog", "Redis": "Redis",
    "Notion": "Notion", "Dell": "Dell"
  };
  def kind:
    if .service == "Google Search Captcha" then
      (if .value == "No" then "works" elif .value == "Yes" then "blocked" else "unknown" end)
    elif .value == "Yes" or .value == "Full" or (.value | test("^[A-Z]{2}$")) then "works"
    elif .value == "No" or .value == "Blocked" or .value == "Originals only" then "blocked"
    else "unknown" end;
  def row_label:
    if .service == "Netflix Catalog" and .value == "Originals only" then "Netflix (Originals only)"
    elif .service == "Google Search Captcha" and .value == "Yes" then "Google Search (captcha)"
    else names[.service] end;

  ([ (.results.custom // [])[] | select(names[.service]) | {service, value: ((.[$v] // "") | plain)} ]
    | map({kind: kind, label: row_label})) as $rows
  | ([ (.results.network // [])[] | select(.service != "DNS resolver")
       | {service, value: ((.[$v] // "") | plain)}
       | select(.value | IN("", "N/A", "null", "Timeout", "RateLimited", "Blocked") | not)
       | select(.value | test(", Low$") | not)
       | (.service | capture("\\((?<s>[^)]*)\\)").s // "") as $source
       | (if .value == "Yes" then [.service | sub(" \\(.*"; "")] else (.value | split(", ")) end)
       | map(select(IN("No", "ISP", "Business", "Education") | not))
       | select(length > 0)
       | join(", ") + " (" + $source + ")" ]) as $flags
  | ($rows | map(select(.kind == "works") | .label) | "works\t" + join(", ")),
    ($rows | map(select(.kind == "blocked") | .label) | "blocked\t" + join(", ")),
    ($rows | map(select(.kind == "unknown") | .label) | "unknown\t" + join(", ")),
    ("flags\t" + ($flags | join(", ")))
'

# Short verdict after the table: what works from this IP and what does not, per IP version
print_summary() {
  local version label kind list title color_name

  for version in ipv4 ipv6; do
    if [[ "$version" == ipv4 ]]; then
      [[ "$IPV6_ONLY" != true && -n "$EXTERNAL_IPV4" ]] || continue
      label="IPv4"
    else
      [[ "$IPV4_ONLY" != true && -n "$EXTERNAL_IPV6" ]] || continue
      label="IPv6"
    fi

    printf "\n%s\n" "$(color HEADER "Summary ($label)")"

    while IFS=$'\t' read -r kind list; do
      case "$kind" in
        works) title="Works"; color_name="SERVICE" ;;
        blocked) title="Not available"; color_name="HEART" ;;
        unknown) title="Not checked"; color_name="NULL" ;;
        flags) title="IP flagged as"; color_name="WARN"; list="${list:-nothing}" ;;
      esac

      [[ -z "$list" ]] && continue
      print_cell "$(color TABLE_HEADER "$title")" 16
      printf "%s\n" "$(color "$color_name" "$list")"
    done < <(jq -r --arg v "$version" "$SUMMARY_FILTER" <<<"$RESULT_JSON")
  done
}

lookup_cloudflare() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://www.cloudflare.com/cdn-cgi/trace" --ip-version "$ip_version")
  while IFS='=' read -r key value; do
    if [[ "$key" == "loc" ]]; then
      echo "$value"
      break
    fi
  done <<<"$response"
}

# iplocation.com answers IPV6_NOT_SUPPORTED for IPv6 addresses and has no IPv6 itself: IPv4 only
# (the IPv6 column used to send the IPv4 address over IPv6)
lookup_iplocation_com() {
  local ip_version="$1"
  local response

  if [[ "$ip_version" != "4" || -z "$EXTERNAL_IPV4" ]]; then
    return
  fi

  response=$(make_request POST "https://iplocation.com" --ip-version 4 --user-agent "$USER_AGENT" \
    --data "ip=$EXTERNAL_IPV4")
  process_json "$response" '.country_code? // empty | select(test("^[A-Z]{2}$"))'
}

lookup_2ip() {
  local ip_version="$1"
  local response

  # api.2ip.io describes the caller's own address, so the transport picks IPv4 or IPv6
  response=$(make_request GET "https://api.2ip.io" --ip-version "$ip_version")
  process_json "$response" ".code"
}

lookup_google() {
  local ip_version="$1"
  local sed_filter='s/.*"[a-z]\{2\}_\([A-Z]\{2\}\)".*/\1/p'
  local sed_fallback_filter='s/.*"[a-z]\{2\}-\([A-Z]\{2\}\)".*/\1/p'
  local response result

  response=$(make_request GET "https://www.google.com" \
    --user-agent "$USER_AGENT" \
    --ip-version "$ip_version")

  result=$(sed -n "$sed_filter" <<<"$response")

  if [[ -z "$result" ]]; then
    result=$(sed -n "$sed_fallback_filter" <<<"$response" | tail -n 1)
  fi
  
  if [[ -z "$result" ]]; then
    local country

    country=$(make_request GET 'https://play.google.com/' --follow --ip-version "$ip_version" \
      --user-agent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' \
      --header 'accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7' \
      --header 'accept-language: en-US;q=0.9' \
      --header 'priority: u=0, i' \
      --header 'sec-ch-ua: "Chromium";v="131", "Not_A Brand";v="24", "Google Chrome";v="131"' \
      --header 'sec-ch-ua-mobile: ?0' \
      --header 'sec-ch-ua-platform: "Windows"' \
      --header 'sec-fetch-dest: document' \
      --header 'sec-fetch-mode: navigate' \
      --header 'sec-fetch-site: none' \
      --header 'sec-fetch-user: ?1' \
      --header 'upgrade-insecure-requests: 1' \
      | grep -oP '<div class="yVZQTb">\K[^<(]+')

	# The first name only; spaces are trimmed by country_code_by_name (xargs failed on an apostrophe)
	country="${country%%$'\n'*}"
	if [[ -n "$country" ]]; then
		# A country name ("Germany"): looked up in COUNTRY_BY_NAME (restcountries.com closed its v3.1 API)
		result=$(country_code_by_name "$country")
	fi  
  fi

  echo "$result"
}

lookup_twitch() {
  local ip_version="$1"
  local response

  response=$(make_request POST "https://gql.twitch.tv/gql" \
    --header 'Client-Id: kimne78kx3ncx6brgo4mv6wki5h1ko' \
    --json '[{"operationName":"VerifyEmail_CurrentUser","variables":{},"extensions":{"persistedQuery":{"version":1,"sha256Hash":"f9e7dcdf7e99c314c82d8f7f725fab5f99d1df3d7359b53c9ae122deec590198"}}}]' \
    --ip-version "$ip_version")
  process_json "$response" ".[0].data.requestInfo.countryCode"
}

lookup_chatgpt() {
  local ip_version="$1"
  local response

  response=$(make_request POST "https://ab.chatgpt.com/v1/initialize" --ip-version "$ip_version" \
    --header "Statsig-Api-Key: client-zUdXdSTygXJdzoE0sWTkP8GKTVsUMF2IRM7ShVO2JAG")
  process_json "$response" ".derived_fields.country"
}

lookup_netflix() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://api.fast.com/netflix/speedtest/v2?https=true&token=YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm&urlCount=1" --ip-version "$ip_version")

  if is_valid_json "$response"; then
    process_json "$response" ".client.location.country"
  else
    echo ""
  fi
}

# api.openai.com answers 403 "unsupported_country_region_territory" where ChatGPT is not offered
lookup_chatgpt_access() {
  local ip_version="$1"
  local response http_code

  response=$(make_request GET "https://api.openai.com/compliance/cookie_requirements" \
    --ip-version "$ip_version" \
    --header "Authorization: Bearer null" \
    --with-status)
  http_code=$(tail -n1 <<<"$response")

  if grep -q "unsupported_country" <<<"$response"; then
    print_value_or_colored "No" "HEART"
  elif [[ "$http_code" == "200" ]]; then
    print_value_or_colored "Yes" "SERVICE"
  fi
}

# Without a key the Anthropic API answers 401 in supported regions and 403 "Request not allowed" elsewhere
lookup_claude_access() {
  local ip_version="$1"
  local response http_code

  response=$(make_request POST "https://api.anthropic.com/v1/messages" \
    --ip-version "$ip_version" \
    --header "anthropic-version: 2023-06-01" \
    --json '{}' \
    --with-status)
  http_code=$(tail -n1 <<<"$response")

  if [[ "$http_code" == "401" ]]; then
    print_value_or_colored "Yes" "SERVICE"
  elif [[ "$http_code" == "403" ]] && grep -q "Request not allowed" <<<"$response"; then
    print_value_or_colored "No" "HEART"
  fi
}

# Netflix shows only its own titles to some regions and to IPs it takes for proxies.
# 81280792 and 70143836 are licensed titles available in most regions; 80018499 opened
# everywhere in our tests and is the control that the title pages work at all
lookup_netflix_catalog() {
  local ip_version="$1"
  local title response checked=0 available=0

  for title in 81280792 70143836; do
    response=$(make_request GET "https://www.netflix.com/title/$title" --follow \
      --ip-version "$ip_version" --user-agent "$USER_AGENT")

    # A Netflix page carries netflix.reactContext; an error page does not and used to count as "Full"
    if ! grep -q 'netflix.reactContext' <<<"$response"; then
      continue
    fi

    checked=$((checked + 1))
    if ! grep -q "Oh no!" <<<"$response"; then
      available=$((available + 1))
    fi
  done

  if ((checked == 0)); then
    return
  fi

  if ((available > 0)); then
    print_value_or_colored "Full" "SERVICE"
    return
  fi

  response=$(make_request GET "https://www.netflix.com/title/80018499" --follow \
    --ip-version "$ip_version" --user-agent "$USER_AGENT")

  if grep -q 'netflix.reactContext' <<<"$response" && ! grep -q "Oh no!" <<<"$response"; then
    print_value_or_colored "Originals only" "HEART"
  fi
}

# Disney+ device registration (same request as in vernette/ipregion): the session says
# whether the service works here and which country it sees
lookup_disney_plus() {
  local ip_version="$1"
  local response

  response=$(make_request POST "https://disney.api.edge.bamgrid.com/graph/v1/device/graphql" \
    --ip-version "$ip_version" \
    --header "Authorization: Bearer $DISNEY_PLUS_API_KEY" \
    --json "$DISNEY_PLUS_JSON_BODY")

  if ! is_valid_json "$response"; then
    return
  fi

  # Some hosting IPs get an error instead of a session: "... description 'Forbidden location'"
  if grep -q "Forbidden location" <<<"$response"; then
    print_value_or_colored "No" "HEART"
    return
  fi

  case "$(process_json "$response" ".extensions.sdk.session.inSupportedLocation")" in
    true)
      process_json "$response" ".extensions.sdk.session.location.countryCode"
      ;;
    false)
      print_value_or_colored "No" "HEART"
      ;;
  esac
}

lookup_spotify() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://accounts.spotify.com/status" --ip-version "$ip_version")

  sed -n 's/.*"geoLocationCountryCode":"\([^"]*\)".*/\1/p' <<<"$response"
}

lookup_deezer() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://www.deezer.com/en/offers" --ip-version "$ip_version")

  echo "$response" | sed -n "s/.*'country': '\(.*\)'.*/\1/p"
}


lookup_reddit() {
  local ip_version="$1"
  local basic_access_token="Basic b2hYcG9xclpZdWIxa2c6"
  local user_agent="Reddit/Version 2025.29.0/Build 2529021/Android 13"
  local response access_token

  response=$(make_request POST "https://www.reddit.com/auth/v2/oauth/access-token/loid" \
    --ip-version "$ip_version" \
    --user-agent "$user_agent" \
    --header "Authorization: $basic_access_token" \
    --json '{"scopes":["email"]}' \
    --with-status)

  if is_reddit_block_page "$response"; then
    print_value_or_colored "Blocked" "HEART"
    return
  fi

  access_token=$(process_json "$(sed '$d' <<<"$response")" ".access_token")

  response=$(make_request POST "https://gql-fed.reddit.com" \
    --ip-version "$ip_version" \
    --user-agent "$user_agent" \
    --header "Authorization: Bearer $access_token" \
    --json '{"operationName":"UserLocation","variables":{},"extensions":{"persistedQuery":{"version":1,"sha256Hash":"f07de258c54537e24d7856080f662c1b1268210251e5789c8c08f20d76cc8ab2"}}}' \
    --with-status)

  if is_reddit_block_page "$response"; then
    print_value_or_colored "Blocked" "HEART"
    return
  fi

  process_json "$(sed '$d' <<<"$response")" ".data.userLocation.countryCode"
}

# Reddit answers datacenter IPs with HTTP 403 and an HTML page "blocked by network security".
# Takes make_request --with-status output (HTTP code on the last line)
is_reddit_block_page() {
  local response="$1"

  [[ "$(tail -n1 <<<"$response")" == "403" ]] && grep -qi "blocked by network security" <<<"$response"
}

lookup_reddit_guest_access() {
  local ip_version="$1"
  local response is_available color_name

  response=$(make_request GET "https://www.reddit.com" --ip-version "$ip_version" --user-agent "$USER_AGENT" \
    --with-status)

  # 2xx/3xx: the site opens; 403: Reddit refuses this IP ("blocked by network security"). A timeout,
  # a failed connection or a 5xx page says nothing: the cell stays empty and shows the reason
  case "$(tail -n1 <<<"$response")" in
    2?? | 3??)
      is_available="Yes"
      color_name="SERVICE"
      ;;
    403)
      is_available="No"
      color_name="HEART"
      ;;
    *)
      return
      ;;
  esac

  print_value_or_colored "$is_available" "$color_name"
}

lookup_youtube() {
  local ip_version="$1"
  local result

  result=$(make_request GET "https://www.youtube.com" --ip-version "$ip_version" --user-agent "$USER_AGENT" \
    | grep -oP '"countryCode":"\K\w+' | head -n 1)

  # YouTube and Google share the region; ask Google when the page has no country
  if [[ ! "$result" =~ ^[A-Z]{2}$ ]]; then
    result=$(lookup_google "$ip_version")
  fi

  echo "$result"
}


lookup_youtube_premium() {
  local ip_version="$1"
  local response is_available

  response=$(make_request GET "https://www.youtube.com/premium" \
    --ip-version "$ip_version" \
    --user-agent "$USER_AGENT" \
    --header "Cookie: SOCS=CAISNQgDEitib3FfaWRlbnRpdHlmcm9udGVuZHVpc2VydmVyXzIwMjUwNzMwLjA1X3AwGgJlbiACGgYIgPC_xAY" \
    --header "Accept-Language: en-US,en;q=0.9")

  # "No" from the page that says so; "Yes" only from a real YouTube page, which carries its config
  # (INNERTUBE_CONTEXT_GL): an error or consent page does not and used to count as "Yes"
  if grep -qi "youtube premium is not available in your country" <<<"$response"; then
    is_available="No"
    color_name="HEART"
  elif grep -q '"INNERTUBE_CONTEXT_GL"' <<<"$response"; then
    is_available="Yes"
    color_name="SERVICE"
  else
    return
  fi

  print_value_or_colored "$is_available" "$color_name"
}

lookup_youtube_music() {
  local ip_version="$1"
  local response is_available

  response=$(make_request GET "https://music.youtube.com/" \
    --ip-version "$ip_version" \
    --user-agent "$USER_AGENT" \
    --header "Cookie: SOCS=CAISNQgDEitib3FfaWRlbnRpdHlmcm9udGVuZHVpc2VydmVyXzIwMjUwNzMwLjA1X3AwGgJlbiACGgYIgPC_xAY" \
    --header "Accept-Language: en-US,en;q=0.9")

  # As in lookup_youtube_premium. The "not available in your area" page is a small page without the
  # config, so it is checked first
  if grep -qi "YouTube Music is not available in your area" <<<"$response"; then
    is_available="No"
    color_name="HEART"
  elif grep -q '"INNERTUBE_CONTEXT_GL"' <<<"$response"; then
    is_available="Yes"
    color_name="SERVICE"
  else
    return
  fi

  print_value_or_colored "$is_available" "$color_name"
}

lookup_google_search_captcha() {
  local ip_version="$1"
  local response is_captcha color_name

  response=$(make_request GET "https://www.google.com/search?q=cats" --ip-version "$ip_version" \
    --user-agent "$USER_AGENT" \
    --header "Accept-Language: en-US,en;q=0.9" --with-status)

  # Google sends an IP it distrusts to its captcha with a redirect to /sorry/ (or answers 429).
  # Otherwise it now answers 200 with a JavaScript check page instead of results, so the old text
  # markers ("unusual traffic") never showed up; that page means no captcha
  case "$(tail -n1 <<<"$response")" in
    429)
      is_captcha="Yes"
      color_name="HEART"
      ;;
    3??)
      if grep -q '/sorry/' <<<"$response"; then
        is_captcha="Yes"
        color_name="HEART"
      else
        return
      fi
      ;;
    200)
      is_captcha="No"
      color_name="SERVICE"
      ;;
    *)
      return
      ;;
  esac

  print_value_or_colored "$is_captcha" "$color_name"
}

lookup_bing() {
  local ip_version="$1"
  local response region market

  response=$(make_request GET "https://www.bing.com/search?q=cats" --follow --ip-version "$ip_version" --user-agent "$USER_AGENT")
  region=$(grep -woP 'Region\s{0,}:\s{0,}"\K[^"]+' <<<"$response" | head -n 1)

  if grep -q 'cn.bing.com' <<<"$response"; then
    region='CN'
  fi

  region="${region:0:2}"

  # WW (worldwide), XL (Latin America) and other market codes are not countries. Then the country
  # Bing itself gives the IP: RevIpCC:"pa" in the page (Bing serves two page variants, both carry it)
  if [[ -z "$region" || "$region" == "WW" || "$region" == "EU" || -z "${COUNTRY_NAMES[$region]+x}" ]]; then
    region=$(grep -oP 'RevIpCC:"\K[A-Za-z]{2}(?=")' <<<"$response" | head -n 1)
    region="${region^^}"
  fi

  # Or the search market Bing picked for the IP, "&mkt=' + encodeURIComponent('es-pa')" (only in one of
  # the variants): its country part (es-pa -> PA; es-xl or en-ww name no country)
  if [[ -z "$region" || "$region" == "WW" || "$region" == "EU" || -z "${COUNTRY_NAMES[$region]+x}" ]]; then
    market=$(grep -oP "&mkt=' ?\+ ?encodeURIComponent\('\K[a-z]{2}-[a-z]{2}(?='\))" <<<"$response" | head -n 1)
    region="${market#*-}"
    region="${region^^}"
  fi

  # Neither: the country login.live.com sees (the same as the Microsoft (account) row)
  if [[ -z "$region" || "$region" == "WW" || "$region" == "EU" || -z "${COUNTRY_NAMES[$region]+x}" ]]; then
    response=$(make_request GET "https://login.live.com" --ip-version "$ip_version" --user-agent "$USER_AGENT")
    region=$(grep -oP '"sRequestCountry":"\K[^"]*' <<<"$response" | head -n 1)
  fi

  echo "$region"
}

lookup_spotify_signup() {

  local ip_version="$1"
  local response status is_country_launched available color_name

  response=$(make_request GET "https://spclient.wg.spotify.com/signup/public/v1/account/?validate=1&key=$SPOTIFY_API_KEY" \
    --ip-version "$ip_version" \
    --header "X-Client-Id: $SPOTIFY_CLIENT_ID" \
    --user-agent "$USER_AGENT")

  if ! is_valid_json "$response"; then
    return
  fi

  # Not "// empty": jq's // would drop a false as well
  status=$(process_json "$response" '.status? | select(. != null) | tostring')
  is_country_launched=$(process_json "$response" '.is_country_launched? | select(. != null) | tostring')

  # Only an answer that says so: an error page or a failed request used to show "Yes"
  if [[ "$status" == "120" || "$status" == "320" || "$is_country_launched" == "false" ]]; then
    available="No"
    color_name="HEART"
  elif [[ "$is_country_launched" == "true" ]]; then
    available="Yes"
    color_name="SERVICE"
  else
    return
  fi

  print_value_or_colored "$available" "$color_name"
}

lookup_amazon_prime() {
  local ip_version="$1"
  local response region

  response=$(make_request GET "https://www.primevideo.com" --follow --ip-version "$ip_version" --user-agent "$USER_AGENT")
  region=$(grep -woP '"currentTerritory":"\K[^"]+' <<<"$response" | head -n 1)

  if grep -qi 'isServiceRestricted' <<<"$response"; then
    print_value_or_colored "No" "HEART"
  else
    echo "${region:0:2}"
  fi
}

# Gemini: the country the Gemini app itself sees. Its page data carries it as an alpha-3 code
# right after ',2,1,200,', e.g. ',2,1,200,"DEU",null' (the pattern oneclickvirt/UnlockTests and
# lmc999/RegionRestrictionCheck look for)
lookup_gemini() {
  local ip_version="$1"
  local response
  local pattern=',2,1,200,"([A-Z]{3})"'

  response=$(make_request GET "https://gemini.google.com/" --follow --ip-version "$ip_version" \
    --user-agent "$USER_AGENT" --header "Accept-Language: en-US,en;q=0.9")

  if [[ "$response" =~ $pattern ]]; then
    echo "${COUNTRY_ALPHA3[${BASH_REMATCH[1]}]:-}"
  fi
}

# Gemini Access: the country Gemini sees (the one Google sees if the Gemini page gives none), looked
# up in Google's list of regions where the Gemini API is available (the approach of vernette/ipregion).
# Names are compared word by word
lookup_gemini_access() {
  local ip_version="$1"
  local country name regions

  country=$(lookup_gemini "$ip_version")
  if [[ ! "$country" =~ ^[A-Z]{2}$ ]]; then
    country=$(lookup_google "$ip_version")
  fi
  if [[ ! "$country" =~ ^[A-Z]{2}$ ]]; then
    return
  fi

  name="${GEMINI_REGION_NAMES[$country]:-${COUNTRY_NAMES[$country]}}"
  regions=$(make_request GET "$GEMINI_REGIONS_URL" --follow --ip-version "$ip_version")

  if [[ -z "$name" ]] || ! grep -q '^[*-] ' <<<"$regions"; then
    return
  fi

  if jq -en --arg md "$regions" --arg name "$name" "$GEMINI_MATCH_FILTER" >/dev/null; then
    print_value_or_colored "Yes" "SERVICE"
  else
    print_value_or_colored "No" "HEART"
  fi
}

# Copilot: the region its API reports to an anonymous visitor. Where Copilot is banned the same
# Cloudflare answers 403 "error code: 1009" (see below), and the row shows Blocked
lookup_copilot() {
  local ip_version="$1"
  local response region

  response=$(make_request GET "https://copilot.microsoft.com/c/api/user?api-version=2" \
    --ip-version "$ip_version" --user-agent "$USER_AGENT")

  if is_valid_json "$response"; then
    # .regionCode? : an array or a string in place of the object gives nothing instead of a jq error
    region=$(process_json "$response" '.regionCode? // empty | strings')
    # Only real country codes, as for Bing: not WW/EU and not codes COUNTRY_NAMES does not know
    if [[ "$region" =~ ^[A-Z]{2}$ && "$region" != "WW" && "$region" != "EU" && -n "${COUNTRY_NAMES[$region]+x}" ]]; then
      echo "$region"
    fi
  fi
}

# copilot.microsoft.com sits behind Cloudflare, which answers "error code: 1009"
# (access from this country is banned) where Copilot is not offered. Elsewhere it redirects
# to copilot.com, which answers 200 from any country: the redirect
# itself means "open", so it is not followed
lookup_copilot_access() {
  local ip_version="$1"
  local response http_code

  response=$(make_request GET "https://copilot.microsoft.com/" \
    --ip-version "$ip_version" --user-agent "$USER_AGENT" --with-status)
  http_code=$(tail -n1 <<<"$response")

  if grep -q "error code: 1009" <<<"$response"; then
    print_value_or_colored "No" "HEART"
  elif [[ "$http_code" =~ ^(200|301|302|307|308)$ ]]; then
    print_value_or_colored "Yes" "SERVICE"
  fi
}

# Without a key the xAI API answers 401 where Grok works, and 403 with a page
# "This service is not available in your region." elsewhere (grok.com answers the same way)
lookup_grok_access() {
  local ip_version="$1"
  local response http_code

  response=$(make_request GET "https://api.x.ai/v1/models" --ip-version "$ip_version" --with-status)
  http_code=$(tail -n1 <<<"$response")

  if [[ "$http_code" == "401" ]]; then
    print_value_or_colored "Yes" "SERVICE"
  elif [[ "$http_code" == "403" ]] && grep -q "not available in your region" <<<"$response"; then
    print_value_or_colored "No" "HEART"
  fi
}

# Services that close themselves to Russia (from the geoblock list of vernette/censorcheck, kept
# where Russia gets a 403 and the Netherlands and Germany do not). 2xx/3xx = open, 403 = blocked
# for this IP: an IP that some databases place in Russia may get it too. Cloudflare's bot check
# also answers 403 now and then, so a 403 is asked up to three times, and its "Just a moment..."
# challenge page is shown as Captcha, not as a block
check_ru_restricted() {
  local url="$1"
  local ip_version="$2"
  local response attempt

  # A 403 is asked up to three times: a block for this IP repeats, while a Cloudflare node can refuse
  # one request and the next one (often through another node) passes, e.g. graylog.org over IPv6
  # from Moldova: 403 from the KIV node, 200 from OTP
  for attempt in 1 2 3; do
    response=$(make_request GET "$url" --ip-version "$ip_version" --user-agent "$USER_AGENT" --with-status)
    [[ "$(tail -n1 <<<"$response")" == "403" && $attempt -lt 3 ]] || break
    sleep 1
  done

  case "$(tail -n1 <<<"$response")" in
    2?? | 3??)
      print_value_or_colored "Yes" "SERVICE"
      ;;
    403)
      if grep -qiE "<title>Just a moment|challenge-platform" <<<"$response"; then
        print_value_or_colored "Captcha" "WARN"
      else
        print_value_or_colored "Blocked" "HEART"
      fi
      ;;
  esac
}

lookup_patreon() { check_ru_restricted "https://www.patreon.com/" "$1"; }
lookup_snyk() { check_ru_restricted "https://snyk.io/" "$1"; }
lookup_swagger() { check_ru_restricted "https://swagger.io/" "$1"; }
lookup_graylog() { check_ru_restricted "https://graylog.org/" "$1"; }
lookup_redis_io() { check_ru_restricted "https://redis.io/" "$1"; }
lookup_notion() { check_ru_restricted "https://www.notion.so/" "$1"; }
lookup_dell() { check_ru_restricted "https://www.dell.com/" "$1"; }

# Address checked in the "network" rows and the transport for the request: these services
# take the address in the URL, so IPv4 transport works for an IPv6 address too
external_ip_for() {
  if [[ "$1" == "6" ]]; then
    echo "$EXTERNAL_IPV6"
  else
    echo "$EXTERNAL_IPV4"
  fi
}

network_transport() {
  if [[ -n "$EXTERNAL_IPV4" && "$IPV6_ONLY" != true ]]; then
    echo 4
  else
    echo 6
  fi
}

# The ipinfo.io widget answer for the IPv4 ($1 = 4) or IPv6 address, fetched once per run: the
# ipinfo.io row and the "Network (ipinfo)" row run in parallel, the first one takes a lock and
# fetches, the other waits for the file. Its HTTP statuses are replayed into the caller's
# STATUS_LOG, so a 429 still shows as RateLimited in both rows.
# ipinfo answers freely only about the address the request comes from; lookups of other addresses
# have a small daily quota. So each address is asked over its own IP version: ipinfo.io has no
# IPv6, its IPv6 host is v6.ipinfo.io
ipinfo_widget() {
  local cache="$WORK_DIR/ipinfo_$1"
  local host="ipinfo.io"
  local i

  if [[ "$1" == "6" ]]; then
    host="v6.ipinfo.io"
  fi

  if mkdir "$cache.lock" 2>/dev/null; then
    STATUS_LOG="$cache.status" make_request GET "https://$host/widget/demo/$(external_ip_for "$1")" \
      --ip-version "$1" >"$cache.tmp"
    mv "$cache.tmp" "$cache"
  else
    for ((i = 0; i < (CURL_TIMEOUT + 2) * 10; i++)); do
      [[ -f "$cache" ]] && break
      sleep 0.1
    done
  fi

  if [[ -n "${STATUS_LOG:-}" && -f "$cache.status" ]]; then
    cat "$cache.status" >>"$STATUS_LOG"
  fi

  cat "$cache" 2>/dev/null
}

# ipinfo.io in one request (it rate-limits repeated ones): the network type (Hosting, ISP,
# Business, Education) followed by the VPN, Proxy, Tor and Relay flags, e.g. "Hosting, VPN"
lookup_ipinfo_network() {
  local response network

  response=$(ipinfo_widget "$1")
  is_valid_json "$response" || return
  network=$(process_json "$response" '
    .data as $d
    | ($d.asn.type // $d.company.type // "") as $type
    | [ (if $type == "isp" then "ISP" elif $type != "" then ($type[:1] | ascii_upcase) + $type[1:] else empty end),
        ($d.privacy // {} | (select(.vpn) | "VPN"), (select(.proxy) | "Proxy"), (select(.tor) | "Tor"), (select(.relay) | "Relay")) ]
    | join(", ")')

  case "$network" in
    "") ;;
    ISP | Business | Education) print_value_or_colored "$network" "SERVICE" ;;
    *) print_value_or_colored "$network" "HEART" ;;
  esac
}

# Hosting flag by ip-api.com (the same demo endpoint as the ip-api.com row)
lookup_ipapi_hosting() {
  local response

  response=$(make_request GET "https://demo.ip-api.com/json/$(external_ip_for "$1")?fields=status,hosting" \
    --ip-version "$(network_transport)" --header "Origin: https://ip-api.com")
  is_valid_json "$response" || return

  case "$(process_json "$response" '.hosting')" in
    true) print_value_or_colored "Yes" "HEART" ;;
    false) print_value_or_colored "No" "SERVICE" ;;
  esac
}

# proxycheck.io: "VPN", "Proxy" and the like, or No. Free without a key: 100 queries a day per IP
lookup_proxycheck() {
  local ip response

  ip=$(external_ip_for "$1")
  response=$(make_request GET "https://proxycheck.io/v2/$ip?vpn=1&asn=1" --ip-version "$(network_transport)")
  is_valid_json "$response" || return

  if [[ "$(process_json "$response" '.status')" == "denied" ]]; then
    print_value_or_colored "RateLimited" "NULL"
    return
  fi

  case "$(jq -r --arg ip "$ip" '.[$ip].proxy? // empty' <<<"$response" 2>/dev/null)" in
    yes) print_value_or_colored "$(jq -r --arg ip "$ip" '.[$ip].type? // "Proxy"' <<<"$response" 2>/dev/null)" "HEART" ;;
    no) print_value_or_colored "No" "SERVICE" ;;
  esac
}

# Scamalytics fraud score of the address, read from its public page (no key, no relay):
# "0, Low" ... "100, Very High". Many services use such scores to decide on a captcha
lookup_scamalytics() {
  local response score risk color_name

  response=$(make_request GET "https://scamalytics.com/ip/$(external_ip_for "$1")"     --ip-version "$(network_transport)" --user-agent "$USER_AGENT")
  score=$(grep -oP 'Fraud Score: ?\K[0-9]+' <<<"$response" | head -n 1)
  risk=$(grep -oiP '\b(very high|high|medium|low)(?= risk)' <<<"$response" | head -n 1)

  if [[ -z "$score" ]]; then
    return
  fi

  case "${risk,,}" in
    low) color_name="SERVICE" ;;
    medium) color_name="WARN" ;;
    *) color_name="HEART" ;;
  esac

  print_value_or_colored "$score, ${risk:-?}" "$color_name"
}

# The resolver that looks up names for this host (or for the proxy, with -p): edns.ip-api.com
# redirects to a random subdomain and reports which resolver asked for it. DoH is bypassed here
lookup_dns_resolver() {
  local response geo country org code

  # One resolver serves both IP versions, and edns.ip-api.com has no IPv6: check it once
  if [[ "$1" == "6" && -n "$EXTERNAL_IPV4" && "$IPV6_ONLY" != true ]]; then
    print_value_or_colored "same as IPv4" "NULL"
    return
  fi

  response=$(make_request GET "https://edns.ip-api.com/json" --follow --system-dns --ip-version "$1")
  is_valid_json "$response" || return

  geo=$(process_json "$response" '.dns.geo // empty')
  country="${geo%% - *}"
  org="${geo#* - }"
  org="${org%%[ ,.]*}"
  code=$(country_code_by_name "$country")

  if [[ -n "$code" ]]; then
    echo "$code $org"
  elif [[ -n "$geo" ]]; then
    echo "${org:-$country}"
  fi
}

lookup_apple() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://gspe1-ssl.ls.apple.com/pep/gcc" --ip-version "$ip_version")
  response="${response//[[:space:]]/}"
  # The answer is a bare code ("DE"); an error page went into the table as it was
  if [[ "$response" =~ ^[A-Z]{2}$ ]]; then
    echo "$response"
  fi
}

lookup_steam() {
  local ip_version="$1"
  local tmpresult

  tmpresult=$(make_request HEAD "https://store.steampowered.com" --ip-version "$ip_version" --user-agent "$USER_AGENT")

  echo "$tmpresult" | grep -oP 'steamCountry=\K[^%;]*'
}


lookup_tiktok() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://www.tiktok.com/api/v1/web-cookie-privacy/config?appId=1988" --ip-version "$ip_version")
  process_json "$response" ".body.appProps.region"
}

# Cloudflare CDN (from vernette/ipregion): the Cloudflare data center that serves this IP, e.g.
# "DE (FRA)". speed.cloudflare.com/meta usually has it in "colo" but not for every address; then the
# airport code comes from /cdn-cgi/trace ("colo=FRA") and its country from get_iata_location
lookup_cloudflare_cdn() {
  local ip_version="$1"
  local response iata country

  response=$(make_request GET "https://speed.cloudflare.com/meta" \
    --ip-version "$ip_version" --header "Referer: https://speed.cloudflare.com")

  if is_valid_json "$response"; then
    iata=$(process_json "$response" '.colo.iata // empty')
    country=$(process_json "$response" '.colo.cca2 // empty')
  fi

  if [[ -z "$iata" ]]; then
    response=$(make_request GET "https://speed.cloudflare.com/cdn-cgi/trace" --ip-version "$ip_version")
    iata=$(sed -n 's/^colo=\([A-Z]\{3\}\)$/\1/p' <<<"$response" | head -n 1)
  fi

  if [[ -z "$country" && -n "$iata" ]]; then
    country=$(get_iata_location "$iata")
    [[ "$country" == "null" ]] && country=""
  fi

  if [[ -n "$country" && -n "$iata" ]]; then
    echo "$country ($iata)"
  else
    echo "${country:-$iata}"
  fi
}

# Microsoft account (from vernette/ipregion): the country login.live.com sees.
# The Bing row uses it only as a fallback for Bing market codes
lookup_microsoft() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://login.live.com" --ip-version "$ip_version" --user-agent "$USER_AGENT")
  grep -oP '"sRequestCountry":"\K[^"]*' <<<"$response" | head -n 1
}

lookup_youtube_cdn() {
  local ip_version="$1"
  local response iata location

  local name

  response=$(make_request GET "https://redirector.googlevideo.com/report_mapping?di=no" --ip-version "$ip_version")
  name=$(awk 'NR == 1 {print $3}' <<<"$response")

  # Node names: Google Global Cache "tzfraa-cd" (two letters + IATA + letter, the pattern of
  # vernette/ipregion) is checked first, so that "tzfraa-abc1" is not read as ABC; then Google's own
  # "fra16s69" and ISP nodes like "isp-fra1" or "isp-name-fra1" (IATA + digit at the start or after "-")
  if [[ "$name" =~ ^[a-z]{2}([a-z]{3})[a-z]-[a-z0-9]+$ ]]; then
    iata="${BASH_REMATCH[1]^^}"
  elif [[ "$name" =~ (^|-)([a-z]{3})[0-9] ]]; then
    iata="${BASH_REMATCH[2]^^}"
  elif [[ -n "$name" ]]; then
    log "$LOG_WARN" "YouTube CDN: unknown node name '$name'"
  fi

  if [[ -z "$iata" ]]; then
    echo ""
    return
  fi

  location=$(get_iata_location "$iata")
  if [[ -n "$location" ]]; then
    echo "$location ($iata)"
  else
    echo "$iata"
  fi
}

lookup_netflix_cdn() {
  local ip_version="$1"
  local response country url iata=""

  response=$(make_request GET "https://api.fast.com/netflix/speedtest/v2?https=true&token=YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm&urlCount=1" --ip-version "$ip_version")

  if ! is_valid_json "$response"; then
    echo ""
    return
  fi

  country=$(process_json "$response" ".targets[0].location.country // empty")
  # The node's airport code is in its address: "https://ipv4-c176-fra002-ix.1.oca.nflxvideo.net/..."
  url=$(process_json "$response" ".targets[0].url // empty")
  if [[ "$url" =~ ^https://ipv[46]-[a-z0-9]+-([a-z]{3})[0-9]+[a-z0-9-]*\. ]]; then
    iata="${BASH_REMATCH[1]^^}"
  fi

  if [[ -n "$country" && -n "$iata" ]]; then
    echo "$country ($iata)"
  else
    echo "$country"
  fi
}

lookup_ookla_speedtest() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://www.speedtest.net/api/js/config-sdk" --ip-version "$ip_version")
  process_json "$response" ".location.countryCode"
}

lookup_jetbrains() {
  local ip_version="$1"
  local response

  response=$(make_request GET "https://data.services.jetbrains.com/geo" --ip-version "$ip_version")
  process_json "$response" ".code"
}

lookup_playstation() {
  local ip_version="$1"
  local tmpresult

  tmpresult=$(make_request HEAD "https://www.playstation.com" --ip-version "$ip_version" --user-agent "$USER_AGENT")

  echo "$tmpresult" | grep -i 'Set-Cookie: country=' | head -n1 | sed 's/.*country=\([A-Z]*\).*/\1/'
}

check_doh() {
    local test_domain="www.google.com"

    local resolvers=(
        "Cloudflare|https://1.1.1.1/dns-query|https://1.1.1.1/dns-query"
        "Quad9|https://9.9.9.9/dns-query|https://9.9.9.9/dns-query"
        "OpenDNS|https://208.67.222.222/dns-query|https://208.67.222.222/dns-query"
        "AdGuard|https://94.140.14.140/dns-query|https://94.140.14.140/dns-query"
    )

    local curl_opts=(-s --max-time 5 --connect-timeout 2 -o /dev/null)

    local entry name doh_url

    SELECTED_DOH_ARGS=()

    # With a SOCKS5 proxy the proxy resolves names itself (socks5h), DoH is not needed
    if [[ -n "$PROXY_ADDR" ]]; then
        return 0
    fi

    if [[ -n "$INTERFACE_NAME" ]]; then
        curl_opts+=(--interface "$INTERFACE_NAME")
    fi

    for entry in "${resolvers[@]}"; do
        IFS="|" read -r name doh_url _ <<<"$entry"

        if curl "${curl_opts[@]}" --doh-url "$doh_url" "https://$test_domain/" 2>/dev/null; then
            log "$LOG_INFO" "Using DoH resolver: $name"
            SELECTED_DOH_ARGS=(--doh-url "$doh_url")
            return 0
        fi
    done

    return 1
}

# Every process below this script (checks, their command substitutions, timeout and curl, the
# spinner, the update check), from /proc: ps is missing in slim images
descendant_pids() {
  local -A children=()
  local stat line pid ppid current
  local -a queue=("$$")

  for stat in /proc/[0-9]*/stat; do
    { read -r line <"$stat"; } 2>/dev/null || continue
    pid=${stat#/proc/}
    pid=${pid%/stat}
    # Not the subshell doing this scan, not zombies (exited, waiting to be reaped)
    [[ "$pid" == "$BASHPID" ]] && continue
    line=${line##*") "}
    [[ "$line" == Z* ]] && continue
    read -r _ ppid _ <<<"$line"
    children[$ppid]+=" $pid"
  done

  while ((${#queue[@]} > 0)); do
    current=${queue[0]}
    queue=("${queue[@]:1}")
    for pid in ${children[$current]:-}; do
      echo "$pid"
      queue+=("$pid")
    done
  done
}

# Ctrl-C or TERM: stop every background check before the EXIT trap removes WORK_DIR, otherwise they
# keep running and print "No such file or directory" for the files they write there. Killing only
# the job subshells is not enough: their command substitutions go on, and a check waiting for curl
# does not even die of the terminal's SIGINT (curl runs under timeout in another process group, and
# bash exits on SIGINT only together with its child). So the whole tree below the script is frozen:
# scan, stop the new processes, scan again until a scan finds none (a process not yet frozen may
# have started the next check meanwhile), then SIGTERM and resume so that they take it
on_signal() {
  local code="$1" round pid
  local -a pids=() fresh=()
  local -A frozen=()

  trap '' INT TERM HUP
  spinner_stop

  if [[ -d /proc/$$ ]]; then
    for ((round = 0; round < 20; round++)); do
      mapfile -t pids < <(descendant_pids)
      fresh=()
      for pid in "${pids[@]}"; do
        [[ -n "${frozen[$pid]:-}" ]] && continue
        frozen[$pid]=1
        fresh+=("$pid")
      done
      ((${#fresh[@]} == 0)) && break
      kill -STOP "${fresh[@]}" 2>/dev/null
    done
    if ((${#frozen[@]} > 0)); then
      kill -TERM "${!frozen[@]}" 2>/dev/null
      kill -CONT "${!frozen[@]}" 2>/dev/null
    fi
  else
    if ((${#CHECK_PIDS[@]} > 0)); then
      kill "${CHECK_PIDS[@]}" 2>/dev/null
    fi
    if [[ -n "$UPDATE_CHECK_PID" ]]; then
      kill "$UPDATE_CHECK_PID" 2>/dev/null
    fi
  fi

  wait 2>/dev/null
  exit "$code"
}

main() {
  parse_arguments "$@"

  # wait -n, which keeps PARALLEL_JOBS checks running, appeared in bash 4.3
  if ((BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3)); then
    log "$LOG_WARN" "bash ${BASH_VERSION%%(*} has no wait -n: checks run one by one"
    PARALLEL_JOBS=1
  fi

  trap 'on_signal 130' INT
  trap 'on_signal 143' TERM
  # A closed terminal (ssh connection lost) must not leave the checks running either
  trap 'on_signal 129' HUP

  install_dependencies
  check_doh

  check_ip_support 4

  check_ip_support 6
  IPV6_SUPPORTED=$?

  get_external_ip
  if [[ -z "$EXTERNAL_IPV4" && -z "$EXTERNAL_IPV6" ]]; then
    fatal "Could not determine the external IP address: no network connection, or the proxy or interface does not work"
  fi
  get_asn
  start_update_check

  # The spinner only makes sense in a terminal: redirected to a file or a pipe it leaves
  # "\r Checking: ..." garbage in the output
  local show_spinner=false
  if [[ "$JSON_OUTPUT" != true && "$VERBOSE" != true && -t 1 ]]; then
    show_spinner=true
    spinner_start
  fi

  case "$GROUPS_TO_SHOW" in
    custom | primary | cdn | network)
      run_service_groups "$GROUPS_TO_SHOW"
      ;;
    *)
      run_service_groups custom primary cdn network
      ;;
  esac

  if [[ "$show_spinner" == true ]]; then
    spinner_stop
  fi

  print_results
}

main "$@"
