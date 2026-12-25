"""
Applet: Gefuehlt und Regen
Summary: Wetter für Kinder
Description: Zeigt Kindern die gefühlte Temperatur und ob es heute noch regnet, mit Daten aus Home Assistant.
Author: seppkurt
"""

load("cache.star", "cache")
load("encoding/json.star", "json")
load("http.star", "http")
load("math.star", "math")
load("render.star", "render")
load("schema.star", "schema")
load("time.star", "time")

DEFAULT_TIMEZONE = "Europe/Berlin"

# Ab diesen Werten gilt eine Stunde als nass.
MIN_MM = 0.2
MIN_PROBABILITY = 40  # wenn es zusätzlich eine Regenmenge gibt
MIN_PROBABILITY_ONLY = 50  # wenn es nur eine Wahrscheinlichkeit gibt

RAIN_CONDITIONS = ["rainy", "pouring", "lightning-rainy", "snowy-rainy", "hail"]
SNOW_CONDITIONS = ["snowy"]

# Bits aus "supported_features" der weather-Entität
FEATURE_DAILY = 1
FEATURE_HOURLY = 2

PALETTE = {
    "b": "#2f8fff",  # Schirm
    "B": "#1560c0",  # Schirm dunkel
    "w": "#ffffff",
    "g": "#c8d0dc",  # Wolke
    "y": "#ffc81e",  # Sonne
    "o": "#ff8c00",  # Sonnenstrahlen
    "k": "#402000",  # Gesicht
    "m": "#f0e6a0",  # Mond
    "s": "#a8e4ff",  # Schneeflocke
}

UMBRELLA = [
    ".........w.........",
    "......bbbBbbb......",
    "....bbbbBBBbbbb....",
    "..bbbbbbBBBbbbbbb..",
    ".bbbbbbBBBBBbbbbbb.",
    ".bbbbbbBBBBBbbbbbb.",
    "bbbbbbbBBBBBbbbbbbb",
    "bb.bbb.BBwBB.bbb.bb",
    "b...b...Bw.B..b...b",
    ".........w.........",
    ".........w.........",
    ".........w.........",
    "......w..w.........",
    "......w..w.........",
    ".......ww..........",
]

SUN = [
    ".........o.........",
    "...o.....o.....o...",
    "....o.........o....",
    "......yyyyyyy......",
    ".....yyyyyyyyy.....",
    "....yyyyyyyyyyy....",
    "....yykkyyykkyy....",
    "....yykkyyykkyy....",
    "oo..yyyyyyyyyyy..oo",
    "....yykyyyyykyy....",
    "....yyykyyykyyy....",
    ".....yyykkkyyy.....",
    "......yyyyyyy......",
    "....o.........o....",
    "...o.....o.....o...",
    ".........o.........",
]

CLOUD = [
    ".......ggggg.......",
    ".....ggggggggg.....",
    "....ggggggggggg....",
    "..ggggggggggggggg..",
    ".ggggkkgggggkkgggg.",
    "gggggkkgggggkkggggg",
    "ggggggggggggggggggg",
    "gggggggkgggkggggggg",
    ".gggggggkkkggggggg.",
    "..ggggggggggggggg..",
]

MOON = [
    ".....mmmm......w...",
    "...mmmm............",
    "..mmmm.............",
    "..mmmm.......w.....",
    ".mmmm..............",
    ".mmmm..............",
    ".mmmmm.............",
    ".mmmmmm.........w..",
    "..mmmmmmm...mm.....",
    "..mmmmmmmmmmmm.....",
    "...mmmmmmmmmm......",
    ".....mmmmmm........",
]

FLAKE = [
    ".......s.s.s.......",
    "........sss........",
    "..s......s......s..",
    "..s.s....s....s.s..",
    "...ss....s....ss...",
    "..sssss..s..sssss..",
    ".......s.s.s.......",
    "........sss........",
    ".......s.s.s.......",
    "..sssss..s..sssss..",
    "...ss....s....ss...",
    "..s.s....s....s.s..",
    "..s......s......s..",
    "........sss........",
    ".......s.s.s.......",
]

# Tropfen (x, y) über dem Schirm; sie fallen in vier Schritten.
DROPS = [(2, 0), (7, 2), (12, 1), (17, 3), (22, 0)]

def number(value):
    """Wandelt einen Wert aus Home Assistant in float um, sonst None."""
    if type(value) in ("int", "float"):
        return float(value)
    if type(value) != "string":
        return None
    text = value.strip()
    digits = text[1:] if text[:1] == "-" else text
    if digits.count(".") > 1 or not digits.replace(".", "").isdigit():
        return None
    return float(text)

# ---------- Home Assistant ----------

def ha_headers(token):
    return {"Authorization": "Bearer " + token, "Content-Type": "application/json"}

def get_state(url, token, entity_id):
    # Zwischenspeichern über cache.star statt ttl_seconds: ältere Pixlet-Versionen kennen das bei http.get nicht.
    key = "state %s %s" % (url, entity_id)
    cached = cache.get(key)
    if cached != None:
        return json.decode(cached)
    res = http.get("%s/api/states/%s" % (url, entity_id), headers = ha_headers(token))
    if res.status_code != 200:
        print("Home Assistant: Status %d für %s" % (res.status_code, entity_id))
        return None
    cache.set(key, res.body(), ttl_seconds = 300)
    return res.json()

def get_forecast(url, token, entity_id, kind):
    key = "forecast %s %s %s" % (url, entity_id, kind)
    cached = cache.get(key)
    if cached != None:
        return json.decode(cached)
    res = http.post(
        "%s/api/services/weather/get_forecasts?return_response" % url,
        headers = ha_headers(token),
        body = json.encode({"entity_id": entity_id, "type": kind}),
    )
    if res.status_code != 200:
        print("Home Assistant: Status %d für Vorhersage %s" % (res.status_code, kind))
        return []
    response = res.json().get("service_response") or {}
    forecast = (response.get(entity_id) or {}).get("forecast") or []
    cache.set(key, json.encode(forecast), ttl_seconds = 600)
    return forecast

# ---------- Gefühlte Temperatur ----------

def to_celsius(value, unit):
    if value != None and unit == "°F":
        return (value - 32) * 5 / 9
    return value

def to_meters_per_second(value, unit):
    factors = {"km/h": 1 / 3.6, "mph": 0.44704, "kn": 0.514444, "ft/s": 0.3048}
    return value * factors.get(unit, 1.0)

def feels_like(weather):
    """Nimmt den Wert des Wetterdienstes, sonst Formel nach Steadman (Temperatur, Feuchte, Wind)."""
    attrs = weather["attributes"]
    unit = attrs.get("temperature_unit")
    given = number(attrs.get("apparent_temperature"))
    if given != None:
        return to_celsius(given, unit)

    temp = to_celsius(number(attrs.get("temperature")), unit)
    humidity = number(attrs.get("humidity"))
    wind = number(attrs.get("wind_speed"))
    if temp == None or humidity == None or wind == None:
        return temp
    wind = to_meters_per_second(wind, attrs.get("wind_speed_unit"))
    vapour = humidity / 100 * 6.105 * math.exp(17.27 * temp / (237.7 + temp))
    return temp + 0.33 * vapour - 0.70 * wind - 4.0

# ---------- Regen ----------

def wet_kind(entry, inches):
    """Gibt "rain", "snow" oder None für einen Vorhersage-Eintrag zurück."""
    condition = entry.get("condition")
    amount = number(entry.get("precipitation"))
    probability = number(entry.get("precipitation_probability"))
    if amount != None:
        if inches:
            amount = amount * 25.4
        wet = amount >= MIN_MM and (probability == None or probability >= MIN_PROBABILITY)
    elif probability != None:
        wet = probability >= MIN_PROBABILITY_ONLY
    else:
        wet = condition in RAIN_CONDITIONS or condition in SNOW_CONDITIONS
    if not wet:
        return None
    return "snow" if condition in SNOW_CONDITIONS else "rain"

def same_day(a, b):
    return a.year == b.year and a.month == b.month and a.day == b.day

def rain_today(weather, hourly, daily, now, timezone):
    """Schaut auf den Rest des heutigen Tages.

    Gibt (kind, when) zurück. kind: "rain", "snow", "dry" oder "unknown".
    when: "now", "today" oder die Stunde, in der es anfängt.
    """
    state = weather["state"]
    inches = weather["attributes"].get("precipitation_unit") == "in"
    if state in RAIN_CONDITIONS:
        return ("rain", "now")

    first = {}  # Art des Niederschlags -> erste Stunde
    if hourly:
        times = [time.parse_time(e["datetime"]).in_location(timezone) for e in hourly]
        step = times[1] - times[0] if len(times) > 1 else time.parse_duration("1h")
        for start, entry in zip(times, hourly):
            if start + step <= now or not same_day(start, now):
                continue
            kind = wet_kind(entry, inches)
            if kind and kind not in first:
                first[kind] = max(start.hour, now.hour)
    else:
        for entry in daily:
            if same_day(time.parse_time(entry["datetime"]).in_location(timezone), now):
                kind = wet_kind(entry, inches)
                if kind:
                    first[kind] = "today"

    # Regen ist die eigentliche Frage und geht deshalb vor Schnee.
    if "rain" in first:
        return ("rain", first["rain"])
    if state in SNOW_CONDITIONS:
        return ("snow", "now")
    if "snow" in first:
        return ("snow", first["snow"])
    if not hourly and not daily:
        return ("unknown", None)
    return ("dry", None)

def rain_text(kind, when, now):
    if kind == "dry":
        return "Heute kein Regen"
    if kind == "unknown":
        return "Regen? Unklar"
    noun = "Regen" if kind == "rain" else "Schnee"
    if when == "now":
        return "Es regnet" if kind == "rain" else "Es schneit"
    if when == "today":
        return "Heute " + noun
    if when == now.hour:
        return "Gleich " + noun
    return "%s ab %d Uhr" % (noun, when)

# ---------- Anzeige ----------

def pixels(rows):
    """Zeichnet ein Bild aus Zeichen; gleiche Nachbarn werden zu einem Streifen."""
    lines = []
    for row in rows:
        runs = []
        for char in row.elems():
            if runs and runs[-1][0] == char:
                runs[-1][1] += 1
            else:
                runs.append([char, 1])
        lines.append(render.Row(
            children = [
                render.Box(width = n, height = 1, color = PALETTE.get(c, "#0000"))
                for c, n in runs
            ],
        ))
    return render.Column(children = lines)

def at(x, y, child):
    return render.Padding(pad = (x, y, 0, 0), child = child)

def umbrella_in_rain():
    umbrella = at(3, 9, pixels(UMBRELLA))
    frames = []
    for step in range(4):
        drops = [
            at(x, (y + step * 2) % 8, render.Box(width = 1, height = 2, color = "#6fc3ff"))
            for x, y in DROPS
        ]
        frames.append(render.Stack(children = drops + [umbrella]))
    return render.Animation(children = frames)

def icon(kind, state):
    if kind == "rain":
        return umbrella_in_rain()
    if kind == "snow":
        return at(3, 5, pixels(FLAKE))
    if kind == "unknown":
        return at(8, 3, render.Text("?", font = "10x20", color = "#888"))
    if state == "clear-night":
        return at(3, 6, pixels(MOON))
    if state in ["sunny", "partlycloudy"]:
        return at(3, 4, pixels(SUN))
    return at(3, 7, pixels(CLOUD))

def temperature_color(temp):
    if temp <= 0:
        return "#9fdcff"
    if temp < 10:
        return "#3fa0ff"
    if temp < 18:
        return "#4fdc5a"
    if temp < 25:
        return "#ffc81e"
    return "#ff5032"

def temperature(temp):
    if temp == None:
        return render.Text("?", font = "10x20", color = "#888")
    rounded = int(math.floor(temp + 0.5))
    color = temperature_color(rounded)
    return render.Row(
        children = [
            render.Text(str(rounded), font = "10x20", color = color),
            at(0, 4, render.Stack(children = [
                render.Box(width = 3, height = 3, color = color),
                at(1, 1, render.Box(width = 1, height = 1, color = "#000")),
            ])),
        ],
    )

def message(text):
    return render.Root(child = render.Box(
        child = render.WrappedText(text, font = "tom-thumb", align = "center", width = 62),
    ))

def screen(temp, kind, when, state, now):
    text_color = {"rain": "#6fc3ff", "snow": "#a8e4ff", "dry": "#ffe08a"}.get(kind, "#888")
    return render.Root(
        delay = 180,
        child = render.Stack(
            children = [
                at(0, 1, render.Box(width = 36, height = 6, child = render.Text("Gefühlt", font = "tom-thumb", color = "#aaa"))),
                at(0, 6, render.Box(width = 36, height = 20, child = temperature(temp))),
                at(38, 0, icon(kind, state)),
                at(0, 26, render.Box(width = 64, height = 6, child = render.Text(rain_text(kind, when, now), font = "tom-thumb", color = text_color))),
            ],
        ),
    )

def local_now(config):
    timezone = config.get("$tz")
    if timezone in [None, "", "UTC", "Local"]:
        timezone = DEFAULT_TIMEZONE
    return time.now().in_location(timezone), timezone

def main(config):
    url = (config.get("ha_url") or "").strip().rstrip("/")
    token = (config.get("ha_token") or "").strip()
    weather_entity = (config.get("weather_entity") or "").strip()
    feels_like_entity = (config.get("feels_like_entity") or "").strip()
    if not url or not token or not weather_entity:
        return message("Bitte Home Assistant einrichten")

    weather = get_state(url, token, weather_entity)
    if weather == None or weather["state"] in ["unavailable", "unknown"]:
        return message("Wetter gerade nicht da")

    temp = None
    if feels_like_entity:
        sensor = get_state(url, token, feels_like_entity)
        if sensor != None:
            temp = to_celsius(number(sensor["state"]), sensor["attributes"].get("unit_of_measurement"))
    if temp == None:
        temp = feels_like(weather)

    features = int(weather["attributes"].get("supported_features") or 0)
    hourly = []
    daily = []
    if features & FEATURE_HOURLY:
        hourly = get_forecast(url, token, weather_entity, "hourly")
    if not hourly and features & FEATURE_DAILY:
        daily = get_forecast(url, token, weather_entity, "daily")

    now, timezone = local_now(config)
    kind, when = rain_today(weather, hourly, daily, now, timezone)
    return screen(temp, kind, when, weather["state"], now)

def get_schema():
    return schema.Schema(
        version = "1",
        fields = [
            schema.Text(
                id = "ha_url",
                name = "Home-Assistant-Adresse",
                desc = "Zum Beispiel http://192.168.1.5:8123. Der Tronbyt-Server muss sie erreichen können.",
                icon = "house",
            ),
            schema.Text(
                id = "ha_token",
                name = "Zugriffstoken",
                desc = "Langlebiges Zugriffstoken aus deinem Home-Assistant-Profil, Bereich Sicherheit.",
                icon = "key",
            ),
            schema.Text(
                id = "weather_entity",
                name = "Wetter-Entität",
                desc = "Zum Beispiel weather.forecast_home. Liefert Wetter und Regenvorhersage.",
                icon = "cloudRain",
            ),
            schema.Text(
                id = "feels_like_entity",
                name = "Sensor für gefühlte Temperatur (optional)",
                desc = "Leer lassen, dann kommt der Wert aus der Wetter-Entität oder wird berechnet.",
                icon = "temperatureHalf",
            ),
        ],
    )
