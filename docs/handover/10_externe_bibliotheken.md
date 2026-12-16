# 10 – Externe Bibliotheken, Dienste und Versionen

Stand 16.12.2026. Das Projekt hat **keine Paketverwaltung** (kein `package.json`, keine `requirements.txt`). Alles Externe wird entweder zur Laufzeit im Browser nachgeladen oder ist Plattformbestandteil.

## Im Browser (Produktion)

| Was | Woher | Festgelegte Version | Tatsächlich ausgeliefert | Wofür |
|---|---|---|---|---|
| `@supabase/supabase-js` | `https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm` (dynamisches `import()`) | nur Hauptversion **2** | `2.120.0` laut jsdelivr (zwischengespeicherte Abfrage vom 08.12.2026; kann inzwischen höher sein) mit den Unterpaketen `auth-js`, `postgrest-js`, `storage-js`, `realtime-js`, `functions-js` in derselben Version | Anmeldung, Datenbankzugriff, Logo-Upload |
| Google Fonts: **Barlow** (400/500/600), **Barlow Condensed** (500/600/700), **Newsreader** (400/600/800, optische Größen 6–72) | `https://fonts.googleapis.com/css2?…` und `https://fonts.gstatic.com` | keine (Google liefert die aktuelle Fassung) | – | Schriften (Fließtext, Überschriften, Zeitung) |

Sonst gibt es keine Fremdbibliotheken: kein Framework, kein CSS-Framework, keine Diagramm- oder Datumsbibliothek. Datumslogik nutzt die eingebaute `Intl`-API des Browsers.

Hinweise:
- Ein neues supabase-js 2.x wird **sofort und ungefragt** an alle Nutzer ausgeliefert. Empfehlung: genaue Version festlegen (z. B. `@supabase/supabase-js@2.120.0/+esm`) und bewusst aktualisieren.
- Google Fonts werden direkt von Google-Servern geladen; dabei wird die IP-Adresse der Nutzer an Google übertragen. In Deutschland wurde das datenschutzrechtlich beanstandet (LG München I, 2022). Für eine private Liga ist das eine Abwägung des Projektinhabers; technisch lassen sich die Schriften auch selbst im Repository ablegen. **[rechtlich nicht geprüft]**
- Die Web-App (ab 0.9.5) benötigt keine weiteren Bibliotheken (`sw.js` ist eigener Code ohne Abhängigkeiten).

## Plattform (Produktion)

| Dienst | Version / Tarif | Quelle |
|---|---|---|
| Supabase-Projekt „ChancenLiga“ | Tarif **Free**, Region **eu-central-1** (Frankfurt), Release-Kanal GA, angelegt 01.12.2026 | Supabase Management-API |
| PostgreSQL | **17.12** (Supabase-Build 17.12.0.002) | `select version()` |
| Erweiterungen | `pg_cron` 1.6.4, `pgcrypto` 1.3, `uuid-ossp` 1.1, `pg_stat_statements` 1.11, `supabase_vault` 0.3.2, `plpgsql` 1.0 | `pg_extension` |
| Supabase Auth, PostgREST, Storage | von Supabase verwaltet, Versionen **[nicht abfragbar]** | – |
| GitHub Pages | statisches Hosting, kein Build (`.nojekyll`) | – |

## Entwicklung und Tests (nur lokal)

| Werkzeug | Version, mit der getestet wurde | Hinweis |
|---|---|---|
| PostgreSQL / `psql` | **16.15** | Live läuft **17.12**. Alle Tests bestehen auf 16; ein Lauf auf 17 wurde **nicht** gemacht. Live laufen dieselben Migrationen auf 17 ohne bekannte Probleme; ob die Testsuite auf 17 unverändert besteht, ist **[ungeprüft]**. Empfehlung: lokal ebenfalls PostgreSQL 17 verwenden. |
| `pgcrypto` | mit PostgreSQL 16 ausgeliefert | vom Mock im Schema `extensions` angelegt |
| Python | 3.13.18 | für `tests/web/server.py` und `flow.py`; nur Standardbibliothek außer Playwright |
| Playwright (Python) | 1.63.0, mit Chromium | `pip install playwright==1.63.0 && playwright install chromium` |
| Bash | beliebige aktuelle Version | Startskripte |

Supabase CLI und Docker werden nicht benutzt, sind aber für Sicherungen empfohlen (siehe `11_wiederherstellung.md`).
