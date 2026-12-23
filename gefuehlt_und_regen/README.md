# Gefühlt und Regen

Zeigt Kindern auf dem Tidbyt oder Tronbyt (64x32) die gefühlte Temperatur und ob es heute noch regnet. Die Daten kommen aus Home Assistant.

## Einstellungen

| Feld | Inhalt |
|---|---|
| `ha_url` | Adresse von Home Assistant, z. B. `http://192.168.1.5:8123` |
| `ha_token` | Langlebiges Zugriffstoken |
| `weather_entity` | Wetter-Entität, z. B. `weather.forecast_home` |
| `feels_like_entity` | Optional: eigener Sensor für die gefühlte Temperatur |

    pixlet render gefuehlt_und_regen.star ha_url=... ha_token=... weather_entity=weather.forecast_home

## Regeln

- **Gefühlte Temperatur:** eigener Sensor, sonst `apparent_temperature` der Wetter-Entität, sonst berechnet aus Temperatur, Feuchte und Wind (Steadman).
- **Regen:** zählt nur, was vom heutigen Tag noch übrig ist. Eine Stunde gilt als nass ab 0,2 mm und, falls angegeben, ab 40 % Wahrscheinlichkeit. Ohne Mengenangabe zählen 50 % Wahrscheinlichkeit oder das vorhergesagte Wetter.
- **Vorhersage:** stündlich, sonst täglich (dann ohne Uhrzeit).

Die Grenzwerte stehen oben in der `.star`-Datei.
