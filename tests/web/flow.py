"""Klickt die Webseite als Admin und als Manager durch (Playwright, Chrome)."""
import os, subprocess, sys, time, datetime, re
from playwright.sync_api import sync_playwright, expect

BASE = 'http://127.0.0.1:8765/index.html'
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.environ.get('SHOTS', os.path.join(HERE, 'shots'))
DB = os.environ.get('TESTDB', 't3')
PGHOST = os.environ.get('PGHOST', '/tmp/pg')
PGUSER = os.environ.get('PGUSER', 'postgres')
problems = []
dialogs = []

TEST_API = """
window.CHANCENLIGA_TEST_API = (() => {
  const call = async (path, body) => {
    const r = await fetch('/api/' + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
    const j = await r.json();
    if (!r.ok) throw new Error(j.error);
    return j.data;
  };
  const uid = () => { const u = sessionStorage.getItem('tu'); return u ? JSON.parse(u).id : null; };
  return {
    rpc: (fn, args = {}) => call('rpc', { uid: uid(), fn, args }),
    select: (table, cols, opt = {}) => call('select', { uid: uid(), table, cols, opt }),
    async signIn(email) { const u = await call('login', { email }); sessionStorage.setItem('tu', JSON.stringify(u)); return u; },
    async signUp(email, pw, name) { const u = await call('signup', { email, name }); sessionStorage.setItem('tu', JSON.stringify(u)); return { user: u, session: {} }; },
    async uploadLogo(path, blob, type) {
      const r = await fetch('/api/upload?path=' + encodeURIComponent(path) + '&uid=' + uid(), { method: 'POST', headers: { 'content-type': type }, body: blob });
      const j = await r.json(); if (!r.ok) throw new Error(j.error);
    },
    logoUrl: path => '/_storage/logos/' + path,
    async signOut() { sessionStorage.removeItem('tu'); },
    changePassword: password => call('password', { uid: uid(), password }),
    pushSupported: () => true,
    pushPermission: () => 'default',
    pushCurrent: async () => sessionStorage.getItem('pushEp'),
    async pushSubscribe() { const ep = 'https://push.example.org/' + uid() + '/1'; sessionStorage.setItem('pushEp', ep); return { endpoint: ep, p256dh: 'B'.repeat(87), auth: 'a'.repeat(22) }; },
    async pushUnsubscribe() { const ep = sessionStorage.getItem('pushEp'); sessionStorage.removeItem('pushEp'); return ep; },
    async currentUser() { const u = sessionStorage.getItem('tu'); return u ? JSON.parse(u) : null; },
  };
})();
"""




def pokal_oeffnen(page):
    """1.5: Reiter Pokal. Ab 2.0: Reiter Wettbewerbe, dann Unterreiter Pokal."""
    nav = page.locator('#bar nav')
    nav.get_by_role('button', name='Zeitung').wait_for()
    nav.get_by_role('button', name=re.compile('^(Wettbewerbe|Pokal)$')).first.wait_for()
    if nav.get_by_role('button', name='Wettbewerbe').count():
        nav.get_by_role('button', name='Wettbewerbe').click()
        page.locator('h1').first.wait_for()
        expect(page.locator('#app h1')).not_to_have_text('')
        sub = page.locator('.wb-nav').get_by_role('button', name='Pokal')
        if sub.count():
            sub.click()
            expect(page.locator('#app h1')).to_contain_text('Pokal')
    else:
        nav.get_by_role('button', name='Pokal').click()

def konto(page, was):
    """Benachrichtigungen/Passwort öffnen: ab 1.0 Knopfleiste unter dem Vereinsbanner, vorher zugeklappte Kästen."""
    page.locator('.konto-leiste, .pw-box').first.wait_for()
    k = page.locator('.konto-leiste [data-act=kl][data-k=%s]' % ('push' if was == 'Benachrichtigungen' else 'pw'))
    if k.count():
        if k.get_attribute('aria-expanded') != 'true':
            k.click()
    else:
        page.locator('.pw-box summary', has_text=was).click()

def psql(sql):
    return subprocess.run(['psql', '-h', PGHOST, '-U', PGUSER, '-d', DB, '-qtAX', '-c', sql],
                          capture_output=True, text=True, check=True).stdout.strip()


def wait_psql(sql, expected, timeout=5.0):
    """Wartet, bis die Abfrage den erwarteten Wert liefert (Speichern läuft im Hintergrund)."""
    end = time.time() + timeout
    while True:
        v = psql(sql)
        if v == expected or time.time() > end:
            return v
        time.sleep(0.2)


def watch(page, who):
    page.on('pageerror', lambda e: problems.append(f'{who} JS-Fehler: {e}'))
    page.on('console', lambda m: m.type == 'error' and problems.append(f'{who} Konsole: {m.text}'))
    page.on('dialog', lambda d: (dialogs.append(d.message), d.accept()))


def toast(page, text, timeout=8000):
    expect(page.locator('#toast')).to_contain_text(text, timeout=timeout)


def mnav(page, name):
    page.locator('#bar nav .tab').first.wait_for(state='attached')
    if page.locator('button.burger').is_visible():
        if not page.locator('#bar.open').count():
            page.locator('button.burger').click()
        expect(page.locator('#bar.open')).to_have_count(1)
        page.wait_for_timeout(300)
    page.locator('#bar nav').get_by_role('button', name=name, exact=True).click()


def area(page, name):
    page.locator('#bar').get_by_role('button', name='Verwaltung').click()
    page.locator('.subnav').get_by_role('button', name=name).click()


def step(name):
    print('  ✓', name, flush=True)


with sync_playwright() as p:
    browser = p.chromium.launch(executable_path='/usr/bin/google-chrome', args=['--no-sandbox'])
    adm_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
    adm_ctx.add_init_script(TEST_API)
    adm = adm_ctx.new_page(); watch(adm, 'Admin')

    # Registrierung Admin
    adm.goto(BASE)
    adm.screenshot(path=f'{OUT}/01_login.png', full_page=True)
    adm.get_by_role('tab', name='Registrieren').click()
    adm.get_by_label('Dein Name in der Liga').fill('Andi')
    adm.get_by_label('E-Mail').fill('admin@x.de')
    adm.get_by_label('Passwort').fill('geheim123')
    adm.get_by_role('button', name='Konto anlegen').click()
    expect(adm.get_by_text('Willkommen in der Chancenliga')).to_be_visible()
    step('Admin registriert, sieht leere Liga')

    psql("update public.profiles set is_admin = true where user_id = (select id from auth.users where email = 'admin@x.de')")
    adm.reload()
    adm.get_by_role('button', name='Verwaltung').click()
    adm.get_by_label('Name').fill('Testsaison 2027')
    adm.get_by_role('button', name='Saison anlegen').click()
    toast(adm, 'Saison angelegt')
    step('Saison angelegt')

    for name in ['Borussia Mönchengladbach', 'FC Schalke 04', 'Borussia Dortmund', '1. FC Köln']:
        adm.get_by_role('checkbox', name=name, exact=True).check()
        toast(adm, 'Verein aufgenommen')
        expect(adm.get_by_role('checkbox', name=name, exact=True)).to_be_checked()
    expect(adm.get_by_text('4 Vereine ausgewählt')).to_be_visible()
    step('4 Vereine aufgenommen')

    # Drei Wochentage abfangen
    adm.get_by_label('Mi', exact=True).check()
    adm.get_by_role('button', name='Spielplan erstellen').click()
    toast(adm, 'Bitte 1 bis 2 Wochentage')
    adm.get_by_label('Höchstens', exact=True).fill('3')
    adm.locator('form[data-submit=maxweek]').get_by_role('button', name='Speichern').click()
    toast(adm, 'höchstens 3 Spieltage pro Woche')
    expect(adm.get_by_text('Wochentage (höchstens 3)')).to_be_visible()
    adm.get_by_label('Mi', exact=True).check()
    adm.get_by_role('button', name='Spielplan erstellen').click()
    toast(adm, 'Spielplan mit 6 Spieltagen erstellt')
    adm.screenshot(path=f'{OUT}/02_admin_planung.png', full_page=True)
    assert [adm.get_by_label(f'Platz {i}').input_value() for i in range(1, 6)] == ['3', '1', '0', '0', '0']
    assert adm.locator('select[name=prev]').count() == 0
    adm.get_by_role('button', name='Saison starten').click()
    toast(adm, 'Saison gestartet')
    assert psql("select bonus_scheme::text from public.seasons where name = 'Testsaison 2027'") == '{3,1,0,0,0}'
    step('Spielplan erstellt, Saison mit Meisterprämie 3/1 gestartet (ohne Vorsaison)')

    # Manager registriert sich
    mgr_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
    mgr_ctx.add_init_script(TEST_API)
    mgr = mgr_ctx.new_page(); watch(mgr, 'Manager')
    mgr.goto(BASE)
    mgr.get_by_role('tab', name='Registrieren').click()
    mgr.get_by_label('Dein Name in der Liga').fill('Bernd')
    mgr.get_by_label('E-Mail').fill('bmg@x.de')
    mgr.get_by_label('Passwort').fill('geheim123')
    mgr.get_by_role('button', name='Konto anlegen').click()
    expect(mgr.get_by_text('Du hast noch keinen Verein')).to_be_visible()
    mgr.get_by_role('button', name='Verein gründen').click()
    expect(mgr.get_by_text('Gründe deinen Verein')).to_be_visible()
    expect(mgr.get_by_role('button', name='Verwaltung')).to_have_count(0)
    step('Manager registriert, sieht Vereinsgründung, keine Verwaltung')

    adm.reload()
    area(adm, 'Vereine')
    adm.get_by_label('Manager für Borussia Mönchengladbach').select_option(label='Bernd')
    toast(adm, 'Manager gespeichert')
    step('Manager BMG zugeordnet')

    mgr.reload()
    expect(mgr.locator('.konto-zahl')).to_have_text('15')
    first = mgr.locator('form.md-form').first
    first.locator('input').fill('5')
    first.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Gespeichert. Frei: 10 Chancen.')
    expect(mgr.locator('.konto-zahl')).to_have_text('10')
    second = mgr.locator('form.md-form').nth(1)
    second.locator('input').fill('20')
    second.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Nicht genug Chancen: verfügbar sind 10')
    second.locator('input').fill('2.5')
    second.get_by_role('button', name='Speichern').click()
    assert second.locator('input').evaluate('e => !e.checkValidity()'), 'Dezimalzahl nicht blockiert'
    expect(mgr.locator('.konto-zahl')).to_have_text('10')
    second.locator('input').fill('3')
    second.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Frei: 7 Chancen')
    mgr.locator('.md').nth(1).get_by_role('button', name='Löschen').click()
    toast(mgr, 'Abgabe gelöscht. Frei: 10 Chancen.')
    mgr.screenshot(path=f'{OUT}/03_manager_verein.png', full_page=True)
    step('Manager: Abgabe, Ablehnung über Budget, Ändern, Löschen')

    # Geheimhaltung: Manager liest fremde Abgaben direkt
    leak = mgr.evaluate("window.CHANCENLIGA_TEST_API.select('submissions','club_id,chances')")
    bmg = psql("select id from public.clubs where short_name = 'BMG'")
    if any(r['club_id'] != bmg for r in leak):
        problems.append('Manager sieht fremde Abgaben!')
    step(f'Geheimhaltung: Manager sieht nur eigene Abgaben ({len(leak)})')

    # Admin handelt als Gegner von BMG an Spieltag 1
    opp = psql("""select c.name from public.matches m join public.matchdays d on d.id = m.matchday_id
                  join public.clubs c on c.id = case when m.home_club_id = (select id from public.clubs where short_name='BMG') then m.away_club_id else m.home_club_id end
                  where d.number = 1 and (select id from public.clubs where short_name='BMG') in (m.home_club_id, m.away_club_id)""")
    adm.get_by_role('button', name='Mein Verein').click()
    adm.get_by_label('Als Verein handeln').select_option(label=opp)
    expect(adm.locator('.vbanner h1')).to_contain_text(opp)
    f = adm.locator('form.md-form').first
    f.locator('input').fill('3')
    f.get_by_role('button', name='Speichern').click()
    toast(adm, 'Frei: 12 Chancen')
    step(f'Admin handelt als {opp}')

    # Spieltage-Ansicht vor Auswertung
    mgr.get_by_role('button', name='Spieltage').click()
    expect(mgr.locator('.md-block').first.locator('.st.ja')).to_have_count(2)
    expect(mgr.locator('.md-block').first.locator('.st[aria-label="noch offen"]')).to_have_count(2)
    mgr.screenshot(path=f'{OUT}/04_spieltage_offen.png', full_page=True)
    step('Spieltage zeigen nur abgegeben/offen')

    # Verschieben in die Vergangenheit, dann auswerten
    area(adm, 'Laufende Saison')
    adm.get_by_role('button', name='Verschieben').first.click()
    gestern = (datetime.datetime.now() - datetime.timedelta(days=1)).strftime('%Y-%m-%d')
    adm.locator('form[data-submit=move] input[name=dl]').fill(gestern)
    adm.get_by_placeholder('Grund, z. B. Feiertag').fill('Test')
    adm.locator('form[data-submit=move]').get_by_role('button', name='Verschieben').click()
    toast(adm, 'Spieltag verschoben')
    adm.get_by_role('button', name='Auswerten').first.click()
    toast(adm, 'Spieltag 1 ausgewertet')
    adm.screenshot(path=f'{OUT}/05_admin_laufend.png', full_page=True)
    step('Spieltag 1 verschoben und ausgewertet')

    # Ergebnis korrigieren: über Budget -> Ablehnung, dann gültig
    adm.get_by_label('Heim').fill('40'); adm.get_by_label('Gast').fill('1')
    adm.get_by_label('Grund', exact=True).fill('Test zu viel')
    adm.get_by_role('button', name='Korrektur speichern').click()
    toast(adm, 'Korrektur abgelehnt')
    adm.get_by_label('Heim').fill('2'); adm.get_by_label('Gast').fill('2')
    adm.get_by_label('Grund', exact=True).fill('Tippfehler')
    adm.get_by_role('button', name='Korrektur speichern').click()
    toast(adm, 'Ergebnis korrigiert')
    area(adm, 'Protokoll')
    expect(adm.locator('.log')).to_contain_text('Tippfehler')
    area(adm, 'Zeitung')
    expect(adm.locator('tr', has_text='Ergebnis korrigiert: Spieltag 1').first).to_be_visible()
    area(adm, 'Laufende Saison')
    step('Korrektur: Ablehnung ins Minus, dann gültige Korrektur, Protokoll')

    # Tabelle
    adm.get_by_role('button', name='Tabelle', exact=True).click()
    expect(adm.locator('.steck tbody tr')).to_have_count(4)
    adm.screenshot(path=f'{OUT}/06_tabelle.png', full_page=True)
    step('Tabelle mit 4 Vereinen')

    # Manager nach Auswertung, auch mobil
    mgr.get_by_role('button', name='Mein Verein').click()
    expect(mgr.locator('.ergebnis').first).to_be_visible()
    mgr.screenshot(path=f'{OUT}/07_manager_nach_auswertung.png', full_page=True)
    mob = browser.new_context(viewport={'width': 390, 'height': 844}, locale='de-DE', timezone_id='Europe/Berlin', device_scale_factor=2)
    mob.add_init_script(TEST_API)
    mp = mob.new_page(); watch(mp, 'Mobil')
    mp.goto(BASE)
    mp.get_by_label('E-Mail').fill('bmg@x.de'); mp.get_by_label('Passwort').fill('x12345')
    mp.get_by_role('button', name='Anmelden').click()
    expect(mp.locator('.zeitung')).to_be_visible()
    mp.screenshot(path=f'{OUT}/08a_mobil_zeitung.png', full_page=True)
    mnav(mp, 'Mein Verein')
    expect(mp.locator('.konto-zahl')).to_be_visible()
    mp.screenshot(path=f'{OUT}/08_mobil_verein.png', full_page=True)
    mnav(mp, 'Tabelle')
    expect(mp.locator('.steck')).to_be_visible()
    mp.screenshot(path=f'{OUT}/09_mobil_tabelle.png', full_page=True)
    step('Mobilansicht')

    # Falsches Passwort / unbekannte E-Mail
    mp.get_by_role('button', name='Abmelden').click()
    mp.get_by_label('E-Mail').fill('niemand@x.de'); mp.get_by_label('Passwort').fill('x12345')
    mp.get_by_role('button', name='Anmelden').click()
    toast(mp, 'E-Mail oder Passwort ist falsch')
    step('Fehlermeldung bei falscher Anmeldung')

    # ===== Eigener Verein =====
    g_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
    g_ctx.add_init_script(TEST_API)
    g = g_ctx.new_page(); watch(g, 'Gina')
    g.goto(BASE)
    g.get_by_role('tab', name='Registrieren').click()
    g.get_by_label('Dein Name in der Liga').fill('Gina')
    g.get_by_label('E-Mail').fill('gina@x.de'); g.get_by_label('Passwort').fill('geheim123')
    g.get_by_role('button', name='Konto anlegen').click()
    g.get_by_role('button', name='Verein gründen').click()
    expect(g.get_by_text('Gründe deinen Verein')).to_be_visible()
    g.get_by_label('Vereinsname').fill('Grumpy Bärchen FC')
    g.get_by_label('Kürzel für die Tabelle (2 bis 5 Zeichen)').fill('grb')
    g.locator('input[name=c1]').fill('#7a1fa2')
    g.locator('input[name=use3]').check()
    g.locator('input[name=c3]').fill('#f2c230')
    expect(g.locator('#vorschau')).to_contain_text('GRB')
    g.get_by_label('Spitzname für die Zeitung (freiwillig, ohne Artikel)').fill('Bärchen')
    expect(g.locator('[data-nickvorschau]')).to_contain_text('Die Bärchen gewinnen 3:1')
    expect(g.locator('[data-nickvorschau]')).to_contain_text('Remis bei den Bärchen')
    g.screenshot(path=f'{OUT}/10_verein_gruenden.png', full_page=True)
    g.locator('input[name=logo]').set_input_files(os.path.join(HERE, 'logo_test.png'))
    g.get_by_role('button', name='Verein gründen').click()
    toast(g, 'Verein gegründet. Willkommen in der Liga!')
    expect(g.locator('.vbanner h1')).to_contain_text('Grumpy Bärchen FC')
    expect(g.locator('img.wappen')).to_be_visible()
    assert g.locator('img.wappen').evaluate('i => i.complete && i.naturalWidth > 0 && i.naturalWidth <= 256'), 'Logo nicht geladen oder nicht verkleinert'
    assert psql("select short_name || ' ' || array_to_string(colors, ',') from public.clubs where name = 'Grumpy Bärchen FC'") == 'GRB #7a1fa2,#ffffff,#f2c230'
    assert psql("select nick || ' ' || nick_genus from public.clubs where name = 'Grumpy Bärchen FC'") == 'Bärchen pl'
    expect(g.locator('.vf')).to_have_attribute('style', re.compile('--vc:#7a1fa2'))
    g.screenshot(path=f'{OUT}/11_verein_gegruendet.png', full_page=True)
    step('Manager gründet Verein mit Farben und Logo (verkleinert)')

    # Logo ändern: falsches Format, dann gültig
    g.locator('input[data-change=logo]').set_input_files(os.path.join(HERE, 'bild.gif'))
    toast(g, 'Bitte ein PNG- oder JPG-Bild wählen.')
    g.locator('input[data-change=logo]').set_input_files(os.path.join(HERE, 'logo_test.png'))
    toast(g, 'Logo gespeichert.')
    step('Logo ändern: GIF abgelehnt, PNG gespeichert')

    # Doppelter Name durch anderen Manager
    h_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
    h_ctx.add_init_script(TEST_API)
    hp = h_ctx.new_page(); watch(hp, 'Hans')
    hp.goto(BASE)
    hp.get_by_role('tab', name='Registrieren').click()
    hp.get_by_label('Dein Name in der Liga').fill('Hans')
    hp.get_by_label('E-Mail').fill('hans@x.de'); hp.get_by_label('Passwort').fill('geheim123')
    hp.get_by_role('button', name='Konto anlegen').click()
    hp.get_by_role('button', name='Verein gründen').click()
    hp.get_by_label('Vereinsname').fill('grumpy bärchen fc')
    hp.get_by_label('Kürzel für die Tabelle (2 bis 5 Zeichen)').fill('HAN')
    hp.get_by_role('button', name='Verein gründen').click()
    toast(hp, 'Diesen Vereinsnamen gibt es schon')
    hp.get_by_label('Vereinsname').fill('Hansa Hinterhof')
    hp.get_by_label('Kürzel für die Tabelle (2 bis 5 Zeichen)').fill('GRB')
    hp.get_by_role('button', name='Verein gründen').click()
    toast(hp, 'Dieses Kürzel gibt es schon')
    step('Doppelter Name und doppeltes Kürzel abgelehnt')

    # Admin: Verein bearbeiten und anlegen
    adm.reload()
    area(adm, 'Vereine')
    adm.locator('tr', has_text='Grumpy Bärchen FC').get_by_role('button', name='Bearbeiten').click()
    ef = adm.locator('form[data-submit=editclub]')
    ef.get_by_label('Vereinsname').fill('Grumpy Bärchen 1910')
    ef.get_by_role('button', name='Speichern').click()
    toast(adm, 'Verein gespeichert.')
    adm.locator('tr', has_text='Borussia Mönchengladbach').get_by_role('button', name='Bearbeiten').click()
    ef = adm.locator('form[data-submit=editclub]')
    expect(ef.get_by_label('Vereinsname')).to_have_value('Borussia Mönchengladbach')
    ef.get_by_label('Spitzname für die Zeitung (freiwillig, ohne Artikel)').fill('Fohlen')
    ef.get_by_label('Erzrivale').select_option(label='1. FC Köln')
    ef.get_by_label('Derby-Gegner').select_option(label='FC Schalke 04')
    ef.get_by_role('button', name='Speichern').click()
    expect(adm.locator('form[data-submit=editclub]')).to_have_count(0)
    assert psql("select nick from public.clubs where short_name = 'BMG'") == 'Fohlen'
    assert psql("select string_agg(c.short_name || ':' || d.rank, ',' order by d.rank) from public.club_derbies d join public.clubs c on c.id = d.rival_id where d.club_id = (select id from public.clubs where short_name = 'BMG')") == 'KOE:1,S04:2'
    nf = adm.locator('form[data-submit=newclub]')
    nf.get_by_label('Vereinsname').fill('Admin Test FC')
    nf.get_by_label('Kürzel').fill('atf')
    nf.get_by_role('button', name='Verein anlegen').click()
    toast(adm, 'Verein angelegt.')
    assert psql("select count(*) from public.clubs where short_name = 'ATF' and manager_id is null") == '1'
    adm.screenshot(path=f'{OUT}/12_admin_vereine.png', full_page=True)
    step('Admin bearbeitet Verein und legt Verein ohne Manager an')

    # ===== Saison beenden und mit Bonus neu starten =====
    sid = psql("select id from public.seasons where name = 'Testsaison 2027'")
    adm.evaluate('''async (sid) => {
      const api = window.CHANCENLIGA_TEST_API;
      await api.rpc('admin_set_max_per_week', { p_season: sid, p_max: 7 });
      const mds = await api.select('matchdays', 'id,number,evaluated_at', { eq: { season_id: sid }, order: [['number', true]] });
      for (const d of mds) {
        if (d.evaluated_at) continue;
        await api.rpc('admin_move_matchday', { p_matchday: d.id, p_new_deadline: new Date(Date.now() - (10 - d.number) * 86400000).toISOString(), p_reason: 'Test' });
        await api.rpc('admin_evaluate_matchday', { p_matchday: d.id });
      }
    }''', sid)
    adm.reload()
    area(adm, 'Laufende Saison')
    adm.get_by_role('button', name='Saison beenden').click()
    toast(adm, 'Saison beendet.')
    adm.locator('form[data-submit=newseason]').get_by_label('Name').fill('Saison 2')
    adm.get_by_role('button', name='Saison anlegen').click()
    toast(adm, 'Saison angelegt')
    for name in ['Borussia Mönchengladbach', 'FC Schalke 04', 'Borussia Dortmund', '1. FC Köln']:
        adm.get_by_role('checkbox', name=name, exact=True).check()
        toast(adm, 'Verein aufgenommen')
    adm.get_by_role('button', name='Spielplan erstellen').click()
    toast(adm, 'Spielplan mit 6 Spieltagen erstellt')
    expect(adm.get_by_label('Prämien der Vorsaison auszahlen')).to_have_value(sid)
    assert [adm.get_by_label(f'Platz {i}').input_value() for i in range(1, 6)] == ['3', '1', '0', '0', '0']
    adm.get_by_label('Platz 1').fill('3'); adm.get_by_label('Platz 2').fill('5')
    adm.get_by_role('button', name='Saison starten').click()
    toast(adm, 'Platz 2 darf keine höhere Prämie bekommen als Platz 1')
    for i, v in enumerate(['6', '6', '2', '1', '0'], 1):
        adm.get_by_label(f'Platz {i}').fill(v)
    adm.screenshot(path=f'{OUT}/13_saisonstart_bonus.png', full_page=True)
    adm.get_by_role('button', name='Saison starten').click()
    toast(adm, 'Saison gestartet')
    s2 = psql("select id from public.seasons where name = 'Saison 2'")
    rows = psql(f"select string_agg(lt.rank || ':' || coalesce((select sum(amount) from public.budget_ledger b where b.season_id = '{s2}' and b.club_id = lt.club_id), 0), ',' order by lt.short_name) from public.league_table('{sid}') lt")
    exp = {1: 18, 2: 16, 3: 15, 4: 15}
    okb = all(int(x.split(':')[1]) == exp[int(x.split(':')[0])] for x in rows.split(','))
    assert okb, 'Bonus falsch: ' + rows
    assert psql(f"select bonus_scheme::text from public.seasons where id = '{s2}'") == '{6,6,2,1,0}'
    adm.get_by_role('button', name='Tabelle', exact=True).click()
    expect(adm.locator('p.regel', has_text='Meisterprämie')).to_contain_text('Platz 1: 6, Platz 2: 6, Platz 3: 2, Platz 4: 1')
    assert adm.locator('.steck .kurz').count() == 0
    adm.screenshot(path=f'{OUT}/14_tabelle_praemie.png', full_page=True)
    step(f'Prämie 3/1 der Vorsaison ausgezahlt ({rows}), neue Prämie 6/6/2/1/0 gespeichert und angezeigt')

    # ===== 0.7: Zeitung, Meldungen, Vereinsseite, Historie, Info, festes Menü =====
    area(adm, 'Zeitung')
    nf = adm.locator('form[data-submit=news]')
    nf.get_by_label('Überschrift').fill('Saison 2 ist gestartet')
    nf.get_by_label('Text').fill('Viel Erfolg allen Managern!\nDie erste Abgabe läuft.')
    nf.get_by_role('button', name='Veröffentlichen').click()
    toast(adm, 'Meldung veröffentlicht')
    adm.locator('tr', has_text='Saison 2 ist gestartet').get_by_role('button', name='Bearbeiten').click()
    expect(adm.get_by_role('button', name='Änderung speichern')).to_be_visible()
    adm.locator('form[data-submit=news]').get_by_label('Überschrift').fill('Saison 2 läuft')
    adm.locator('form[data-submit=news]').get_by_role('button', name='Änderung speichern').click()
    toast(adm, 'Meldung gespeichert')
    step('Admin veröffentlicht und bearbeitet eine Meldung')

    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(adm.locator('.rubrik-meister')).to_be_visible()
    meisterkopf = adm.locator('.aufmacher h2').inner_text()
    assert meisterkopf == psql(f"select headline from public.season_reports where season_id = '{sid}'"), meisterkopf
    expect(adm.locator('.meldung h3').first).to_have_text('Saison 2 läuft')
    farbe = adm.locator('.meldung h3').first.evaluate('e => getComputedStyle(e).color')
    assert farbe == 'rgb(184, 50, 42)', farbe
    adm.screenshot(path=f'{OUT}/15_zeitung_vor_spieltag.png', full_page=True)
    step(f'Meisterbericht als Aufmacher: „{meisterkopf}“, Meldung rot')
    # Meldung bis zur nächsten Auswertung
    area(adm, 'Zeitung')
    nf = adm.locator('form[data-submit=news]')
    nf.get_by_label('Überschrift').fill('Nur bis zur Auswertung')
    nf.get_by_label('In der Zeitung bis').select_option('auswertung')
    nf.get_by_role('button', name='Veröffentlichen').click()
    toast(adm, 'Meldung veröffentlicht')
    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(adm.locator('.meldung h3', has_text='Nur bis zur Auswertung')).to_have_count(1)
    # erster Spieltag der Saison 2 auswerten
    adm.evaluate('''async (sid) => {
      const api = window.CHANCENLIGA_TEST_API;
      const mds = await api.select('matchdays', 'id,number', { eq: { season_id: sid }, order: [['number', true]] });
      const ms = await api.select('matches', 'id,home_club_id,away_club_id', { eq: { matchday_id: mds[0].id } });
      await api.rpc('submit_chances', { p_match: ms[0].id, p_chances: 6, p_club: ms[0].home_club_id });
      await api.rpc('submit_chances', { p_match: ms[0].id, p_chances: 1, p_club: ms[0].away_club_id });
      await api.rpc('submit_chances', { p_match: ms[1].id, p_chances: 2, p_club: ms[1].home_club_id });
      await api.rpc('submit_chances', { p_match: ms[1].id, p_chances: 2, p_club: ms[1].away_club_id });
      await api.rpc('admin_move_matchday', { p_matchday: mds[0].id, p_new_deadline: new Date(Date.now() - 60000).toISOString(), p_reason: 'Test' });
      await api.rpc('admin_evaluate_matchday', { p_matchday: mds[0].id });
    }''', s2)
    adm.reload()
    expect(adm.locator('.aufmacher h2')).not_to_have_text('Saison 2 läuft')
    expect(adm.locator('.bericht')).to_have_count(1)
    expect(adm.locator('.meldung h3', has_text='Nur bis zur Auswertung')).to_have_count(0)
    expect(adm.locator('.meldung h3', has_text='Saison 2 läuft')).to_have_count(1)
    expect(adm.locator('.zeitung .ergliste li')).to_have_count(2)
    expect(adm.locator('.minitab tr')).to_have_count(4)
    head = adm.locator('.aufmacher h2').inner_text()
    assert head == psql(f"select headline from public.match_reports r join public.matchdays d on d.id = r.matchday_id where d.season_id = '{s2}' order by weight desc limit 1"), head
    adm.screenshot(path=f'{OUT}/16_zeitung.png', full_page=True)
    step(f'Zeitung: Aufmacher „{head}“, Bericht, Meldung, Ergebnisse, Tabelle')

    adm.get_by_role('button', name='Spieltage').click()
    expect(adm.locator('.md-block').first.locator('p.small.muted')).to_have_count(2)
    adm.get_by_role('button', name='Tabelle', exact=True).click()
    adm.locator('.steck').get_by_role('button', name='Grumpy Bärchen 1910').count()
    adm.locator('.steck button.clublink').first.click()
    expect(adm.locator('.vbanner h1')).to_be_visible()
    assert adm.locator('.fakt').count() >= 6
    expect(adm.locator('.ergliste li')).to_have_count(1)
    adm.screenshot(path=f'{OUT}/17_vereinsseite.png', full_page=True)
    step('Vereinsseite öffentlich: Banner, Fakten, Spiele')

    # Sterne: Meister der Testsaison 2027
    champ = psql(f"select c.name from public.champions() ch join public.clubs c on c.id = ch.club_id where ch.season_id = '{sid}' limit 1")
    adm.get_by_role('button', name='Historie', exact=True).click()
    expect(adm.locator('.adm').first).to_contain_text('Testsaison 2027')
    expect(adm.locator('.adm').first).to_contain_text(champ)
    expect(adm.locator('.adm .sterne-klein').first).to_have_text('★')
    expect(adm.locator('.steck tbody tr')).to_have_count(4)
    adm.screenshot(path=f'{OUT}/18_historie.png', full_page=True)
    step(f'Historie: Meisterliste mit {champ} und Stern, ewige Tabelle')

    adm.get_by_role('button', name='Info').click()
    expect(adm.get_by_role('heading', name='So funktioniert die Chancenliga')).to_be_visible()
    if os.environ.get('EXPECT_VERSION') in ('1.5', '2.0'):
        for h in ['Dein Einstieg', 'Liga', 'Pokal', 'Ligen, Auf- und Abstieg', 'Zweiter Verein']:
            expect(adm.get_by_role('heading', name=h, exact=True)).to_be_visible()
        adm.get_by_text('Alle Pokal-Regeln').click()
        expect(adm.get_by_text('ab dem 6. gilt Sudden Death')).to_be_visible()
        expect(adm.get_by_text('In welcher Liga lande ich?')).to_be_visible()
    adm.screenshot(path=f'{OUT}/19_info.png', full_page=True)
    step('Infoseite')

    # festes Menü
    adm.get_by_role('button', name='Verwaltung').click()
    adm.mouse.wheel(0, 3000); adm.wait_for_timeout(300)
    box = adm.locator('#bar').bounding_box()
    assert box and abs(box['y']) < 2, box
    adm.locator('#bar').get_by_role('button', name='Tabelle', exact=True).click()
    expect(adm.locator('.steck')).to_be_visible()
    step('Kopfmenü bleibt beim Scrollen sichtbar')

    # Mein Verein im Vereinsdesign, Handyansichten
    mgr.reload()
    mgr.get_by_role('button', name='Mein Verein').click()
    expect(mgr.locator('.vbanner')).to_be_visible()
    mgr.screenshot(path=f'{OUT}/20_mein_verein_banner.png', full_page=True)
    mp.get_by_label('E-Mail').fill('bmg@x.de'); mp.get_by_label('Passwort').fill('x12345')
    mp.get_by_role('button', name='Anmelden').click()
    mnav(mp, 'Zeitung')
    expect(mp.locator('.zeitung')).to_be_visible()
    mp.screenshot(path=f'{OUT}/21_mobil_zeitung.png', full_page=True)
    mnav(mp, 'Tabelle')
    expect(mp.locator('.steck .kurzname').first).to_be_visible()
    expect(mp.locator('.steck th.opt').first).to_be_hidden()
    sw = mp.evaluate('document.documentElement.scrollWidth')
    assert sw <= 391, sw
    mp.screenshot(path=f'{OUT}/22_mobil_tabelle.png', full_page=True)
    mp.locator('.steck button.clublink').first.click()
    expect(mp.locator('.vbanner')).to_be_visible()
    mp.screenshot(path=f'{OUT}/23_mobil_verein.png', full_page=True)
    mnav(mp, 'Historie')
    sw = mp.evaluate('document.documentElement.scrollWidth')
    assert sw <= 391, sw
    mp.screenshot(path=f'{OUT}/24_mobil_historie.png', full_page=True)
    step('Handy: Zeitung, schmale Tabelle ohne Querscrollen, Vereinsseite, Historie')

    # ===== 0.8: Verschiebung in der Zeitung, abgelaufene Meldung, Derby auf der Vereinsseite =====
    area(adm, 'Zeitung')
    expect(adm.locator('tr', has_text='Nur bis zur Auswertung').first).to_contain_text('abgelaufen')
    area(adm, 'Laufende Saison')
    adm.locator('tr', has_text='bereit zur Auswertung').count()
    adm.locator('button[data-act=moveopen]').first.click()
    mf = adm.locator('form[data-submit=move]')
    mf.locator('input[name=dl]').fill('2030-03-05')
    mf.locator('input[name=reason]').fill('Pokalwoche')
    expect(mf.locator('input[name=publish]')).to_be_checked()
    mf.get_by_role('button', name='Verschieben').click()
    toast(adm, 'Spieltag verschoben')
    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    vm = adm.locator('.meldung', has_text='verschoben')
    expect(vm).to_contain_text('Neuer Abgabeschluss: Di., 05.03.2030, 20:00 Uhr')
    expect(vm).to_contain_text('Grund: Pokalwoche')
    adm.screenshot(path=f'{OUT}/25_zeitung_verschiebung.png', full_page=True)
    step('Verschiebung erscheint in der Zeitung mit neuem Abgabeschluss und Grund')
    adm.locator('.minitab button.clublink', has_text='Borussia Mönchengladbach').click()
    expect(adm.locator('.fakt', has_text='Erzrivale')).to_contain_text('1. FC Köln')
    expect(adm.locator('.fakt', has_text='Derby')).to_contain_text('FC Schalke 04')
    expect(adm.locator('.vbanner .meta')).to_contain_text('Die Fohlen')
    adm.screenshot(path=f'{OUT}/26_vereinsseite_08.png', full_page=True)
    adm.get_by_role('button', name='Historie', exact=True).click()
    expect(adm.locator('.adm').first).to_contain_text('4 Vereine')
    step('Vereinsseite mit Spitzname, Erzrivale, Derby; Teilnehmerzahl in der Historie')

    # ===== 0.9: Umfrage, KI-Verein, Anmeldephase, doppelte Runde =====
    area(adm, 'Zeitung')
    pf = adm.locator('form[data-submit=poll]')
    pf.locator('input[name=question]').fill('Wollt ihr mehr Interviews?')
    pf.locator('textarea[name=options]').fill('Ja, mehr\nNein\nEgal')
    pf.get_by_role('button', name='Umfrage veröffentlichen').click()
    toast(adm, 'Umfrage veröffentlicht')
    step('Admin stellt eine Umfrage')
    mgr.get_by_role('button', name='Zeitung').click()
    um = mgr.locator('.umfrage', has_text='Wollt ihr mehr Interviews?')
    um.get_by_label('Ja, mehr').check()
    um.get_by_role('button', name='Abstimmen').click()
    toast(mgr, 'Danke für deine Stimme')
    um = mgr.locator('.umfrage', has_text='Wollt ihr mehr Interviews?')
    expect(um).to_contain_text('1 Stimme')
    expect(um).to_contain_text('100 % · 1')
    expect(um.get_by_role('button', name='Abstimmen')).to_have_count(0)
    mgr.screenshot(path=f'{OUT}/27_umfrage.png', full_page=True)
    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(adm.locator('.umfrage', has_text='Wollt ihr mehr Interviews?')).to_contain_text('100 %')
    step('Manager stimmt ab, Ergebnis sofort für alle sichtbar, keine zweite Stimme')
    area(adm, 'Vereine')
    nf = adm.locator('form[data-submit=newclub]')
    nf.get_by_label('Vereinsname').fill('KI Kickers')
    nf.get_by_label('Kürzel').fill('KIK')
    nf.locator('input[name=ki]').check()
    nf.get_by_role('button', name='Verein anlegen').click()
    toast(adm, 'KI-Verein angelegt')
    expect(adm.locator('tr', has_text='KI Kickers').first.locator('.tag.ki')).to_be_visible()
    expect(adm.get_by_label('Manager für KI Kickers')).to_be_disabled()
    step('KI-Verein angelegt, ohne Manager')
    psql("update public.matchdays set evaluated_at = coalesce(evaluated_at, now()) where season_id in (select id from public.seasons where status = 'laufend')")
    psql("update public.seasons set status = 'beendet' where status = 'laufend'")
    mgr.reload()
    mgr.get_by_role('button', name='Mein Verein').click()
    mgr.get_by_role('button', name='Für die nächste Saison anmelden').click()
    toast(mgr, 'Angemeldet')
    expect(mgr.locator('.anmeldung')).to_contain_text('ist bei der nächsten Saison dabei')
    mgr.screenshot(path=f'{OUT}/28_anmeldung.png', full_page=True)
    step('Nach Saisonende: Manager meldet sich für die nächste Saison an')
    adm.reload()
    area(adm, 'Vorbereitung')
    adm.locator('form[data-submit=newseason] input[name=name]').fill('Saison 0.9')
    adm.locator('form[data-submit=newseason]').get_by_role('button', name='Saison anlegen').click()
    toast(adm, 'Saison angelegt')
    if adm.locator('#seasonSel').count():
        adm.locator('#seasonSel').select_option(label='Saison 0.9')
    expect(adm.get_by_role('checkbox', name=re.compile('Borussia Mönchengladbach'))).to_be_checked()
    expect(adm.get_by_role('checkbox', name='KI Kickers KI')).not_to_be_checked()
    expect(adm.locator('input[name=double]')).to_be_visible()
    adm.screenshot(path=f'{OUT}/29_neue_saison.png', full_page=True)
    step('Neue Saison: angemeldeter Verein vorausgewählt, KI nicht, doppelte Runde wählbar')

    # ===== 0.9.5 =====
    for name in ['FC Schalke 04', 'Borussia Dortmund', '1. FC Köln']:
        cb = adm.get_by_role('checkbox', name=re.compile('^' + re.escape(name)))
        if not cb.is_checked():
            cb.check(); toast(adm, 'Verein aufgenommen')
    adm.wait_for_timeout(800)
    ivf = adm.locator('form[data-submit=ivrules]')
    ivf.get_by_label('Interviews mindestens').fill('1'); ivf.get_by_label('Interviews höchstens').fill('6')
    for lab, v in (('ab 100 %', '3'), ('ab 75 %', '2'), ('ab 50 %', '1'), ('ab 25 %', '0')):
        ivf.get_by_label(lab).fill(v)
    ivf.get_by_role('button', name='Interview-Regeln speichern').click()
    toast(adm, 'Interview-Regeln gespeichert')
    step('Interview-Regeln in der Vorbereitung gespeichert')
    adm.get_by_role('button', name='Spielplan erstellen').click()
    toast(adm, 'Spielplan mit')
    adm.get_by_role('button', name='Saison starten').click()
    toast(adm, 'Saison gestartet')
    expect(adm.locator('.subnav button.on')).to_have_text('Laufende Saison')
    adm.screenshot(path=f'{OUT}/30_admin_saison.png', full_page=True)
    step('Verwaltung mit Untermenü, nach dem Start automatisch „Laufende Saison“')

    mgr.reload()
    mgr.get_by_role('button', name='Mein Verein').click()
    expect(mgr.locator('.schnitt')).to_contain_text('Noch 6 Spiele, im Schnitt')
    first = mgr.locator('form[data-submit=chances]').first
    dialogs.clear()
    first.locator('input').fill('14'); first.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Gespeichert')
    assert dialogs and 'Wirklich speichern' in dialogs[-1], dialogs
    dialogs.clear()
    first = mgr.locator('form[data-submit=chances]').first
    first.locator('input').fill('2'); first.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Gespeichert')
    assert not dialogs, dialogs
    mgr.screenshot(path=f'{OUT}/31_schnitt.png', full_page=True)
    step(f'Schnitt beim Konto, Warnung bei 14 Chancen („{dialogs[-1] if dialogs else "…"}“), keine bei 2')

    mgr.locator('details.iv', has=mgr.locator('form[data-kind=meistertipp]')).locator('summary').click()
    mf = mgr.locator('form[data-kind=meistertipp]')
    mf.locator('select').select_option(label='Wir, natürlich!')
    mf.get_by_role('button', name='Tipp abgeben').click()
    toast(mgr, 'Tipp gespeichert')
    step('Meistertipp zum Saisonstart abgegeben')

    # Spieltag 1 auswerten, Kommentare und Archiv
    s3 = psql("select id from public.seasons where name = 'Saison 0.9'")
    for k in (1, 2):
        psql(f"update public.matchdays set deadline = now() - interval '{3 - k} day' where season_id = '{s3}' and number = {k}")
        psql(f"select public._cron_evaluate(true)")
    mgr.reload()
    mgr.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(mgr.locator('.archiv select')).to_have_value('2')
    mgr.locator('.aufmacher .kom-toggle').click()
    mgr.locator('.aufmacher textarea').fill('Was für ein Spiel!')
    mgr.locator('.aufmacher form[data-submit=kom]').get_by_role('button', name='Senden').click()
    toast(mgr, 'Kommentar veröffentlicht')
    expect(mgr.locator('.aufmacher .kom-toggle')).to_contain_text('1 Kommentar')
    expect(mgr.locator('.aufmacher .kom-item')).to_contain_text('Was für ein Spiel!')
    mgr.screenshot(path=f'{OUT}/32_kommentar.png', full_page=True)
    adm.reload()
    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(adm.locator('.aufmacher .kom-toggle')).to_contain_text('1 Kommentar')
    adm.locator('.aufmacher .kom-toggle').click()
    expect(adm.locator('.aufmacher .kom-item').get_by_role('button', name='Löschen')).to_be_visible()
    step('Kommentar geschrieben, für alle sichtbar, Admin kann löschen')
    mgr.locator('.archiv button.pfeil').first.click()
    expect(mgr.locator('.archiv-hinweis')).to_be_visible()
    expect(mgr.locator('.archiv select')).to_have_value('1')
    expect(mgr.locator('.rubrik', has_text='Tabelle nach Spieltag 1')).to_be_visible()
    expect(mgr.locator('.tipp')).to_contain_text('Die Liga hat einen Favoriten')
    expect(mgr.locator('.tipp-bar')).to_have_count(1)
    mgr.screenshot(path=f'{OUT}/33_archiv.png', full_page=True)
    mgr.locator('.archiv-hinweis').get_by_role('button', name='Zur aktuellen Ausgabe').click()
    expect(mgr.locator('.archiv select')).to_have_value('2')
    step('Zeitungsarchiv: Pfeil zurück zu Spieltag 1, Tabelle nach Spieltag 1, zurück zur aktuellen Ausgabe')

    # Doppelspieltag: zwei Spieltage am selben Abend = eine Ausgabe
    for k in (3, 4):
        psql(f"update public.matchdays set deadline = now() - interval '{5 - k} minute' where season_id = '{s3}' and number = {k}")
    psql("select public._cron_evaluate(true)")
    mgr.reload()
    expect(mgr.locator('.kopf')).to_contain_text('Doppelspieltag 3 und 4')
    expect(mgr.locator('aside .rubrik', has_text='Ergebnisse Spieltag')).to_have_count(2)
    expect(mgr.locator('.archiv select option')).to_have_count(3)
    expect(mgr.locator('.archiv select')).to_have_value('4')
    expect(mgr.locator('.bericht')).to_have_count(3)
    mgr.screenshot(path=f'{OUT}/33b_doppelspieltag.png', full_page=True)
    step('Doppelspieltag: Spieltage 3 und 4 in einer Ausgabe mit allen Berichten und Ergebnissen')

    # Ergebniskorrektur erscheint als Meldung
    area(adm, 'Laufende Saison')
    cf = adm.locator('form[data-submit=correct]')
    cf.get_by_label('Heim').fill('0'); cf.get_by_label('Gast').fill('0')
    cf.get_by_label('Grund').fill('Test Korrekturmeldung')
    adm.get_by_role('button', name='Korrektur speichern').click()
    toast(adm, 'Ergebnis korrigiert')
    adm.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(adm.locator('.meldung, .aufmacher', has_text='Test Korrekturmeldung').first).to_be_visible()
    step('Ergebniskorrektur steht automatisch in der Zeitung')

    # Interviews: Harry ansetzen, beantworten, im Bericht
    area(adm, 'Interviews')
    hf = adm.locator('form[data-submit=ivassign]')
    hf.get_by_label('Verein').select_option(label='Borussia Mönchengladbach')
    hf.get_by_label('Eigene Frage', exact=True).fill('Wer wird Meister?')
    hf.get_by_label('Antworten zur eigenen Frage').fill('Wir natürlich\nDie anderen')
    hf.get_by_role('button', name='Harry losschicken').click()
    toast(adm, 'Harry ist unterwegs')
    expect(adm.locator('.adm', has_text='Wer wird Meister?')).to_be_visible()
    adm.screenshot(path=f'{OUT}/38_admin_interviews.png', full_page=True)
    mgr.reload()
    mgr.locator('#bar').get_by_role('button', name='Zeitung').click()
    expect(mgr.locator('.harry-hinweis')).to_contain_text('Harry Hirsch wartet')
    mgr.locator('.harry-hinweis').get_by_role('button', name='Zum Interview').click()
    expect(mgr.locator('.harry')).to_contain_text('Wer wird Meister?')
    expect(mgr.locator('.iv', has_text='Wer wird Meister?')).to_have_attribute('open', '')
    expect(mgr.locator('.iv', has_text='Wer wird Meister?').locator('summary')).to_contain_text(re.compile(r'offen · Antwort bis .+, 20:00 Uhr'))
    mgr.locator('.iv', has_text='Wer wird Meister?').get_by_label('Wir natürlich').check()
    mgr.locator('.iv', has_text='Wer wird Meister?').get_by_role('button', name='Antworten').click()
    toast(mgr, 'Antwort gespeichert')
    expect(mgr.locator('.iv', has_text='Wer wird Meister?')).to_contain_text('erledigt')
    mgr.screenshot(path=f'{OUT}/39_interview_spieler.png', full_page=True)
    nxt = psql(f"select min(number) from public.matchdays where season_id = '{s3}' and evaluated_at is null")
    row = mgr.locator('li.md', has=mgr.locator('.md-no', has_text=re.compile(f'^Spieltag {nxt}$')))
    row.locator('input[name=n]').fill('0'); row.get_by_role('button', name='Speichern').click()
    toast(mgr, 'Gespeichert')
    psql(f"update public.matchdays set deadline = now() - interval '1 minute' where season_id = '{s3}' and number = {nxt}")
    psql("select public._cron_evaluate(true)")
    rep = psql(f"select count(*) from public.match_reports where season_id = '{s3}' and body like '%Wer wird Meister?%Wir natürlich%'")
    assert rep == '1', rep
    step('Harry angesetzt, Spieler sieht Hinweis und antwortet, Antwort steht im Spielbericht')

    area(adm, 'Interviews')
    adm.locator('.katalog details').first.locator('summary').click()
    qf = adm.locator('form[data-submit=ivq]').first
    expect(qf.locator('input[name=text]')).to_be_visible()
    adm.wait_for_timeout(300)  # Seite kann nach dem Wechsel in „Interviews“ noch einmal neu zeichnen
    qf = adm.locator('form[data-submit=ivq]').first
    qf.locator('input[name=text]').fill('Derbyzeit gegen {O}! Wer gewinnt das Duell?')
    expect(qf.locator('input[name=text]')).to_have_value('Derbyzeit gegen {O}! Wer gewinnt das Duell?')
    qf.get_by_role('button', name='Frage speichern').click()
    toast(adm, 'Frage gespeichert')
    assert wait_psql("select count(*) from public.interview_questions where text = 'Derbyzeit gegen {O}! Wer gewinnt das Duell?'", '1') == '1'
    step('Fragenkatalog: Frage geändert')

    # Mitglieder, Passwort setzen
    area(adm, 'Mitglieder')
    row = adm.locator('tr', has_text='bmg@x.de')
    expect(row).to_contain_text('Borussia Mönchengladbach')
    row.get_by_role('button', name='Neues Passwort').click()
    adm.locator('form[data-submit=setpw] input').fill('Start123')
    adm.locator('form[data-submit=setpw]').get_by_role('button', name='Passwort setzen').click()
    toast(adm, 'Passwort für')
    assert psql("select encrypted_password = extensions.crypt('Start123', encrypted_password) from auth.users where email = 'bmg@x.de'") == 't'
    adm.screenshot(path=f'{OUT}/34_mitglieder.png', full_page=True)
    step('Mitgliederliste mit E-Mail und Verein, vorläufiges Passwort gesetzt')

    # Spieler ändert sein Passwort
    mgr.get_by_role('button', name='Mein Verein').click()
    konto(mgr, 'Passwort ändern')
    mgr.get_by_label('Neues Passwort', exact=True).fill('Mein999')
    mgr.get_by_label('Neues Passwort wiederholen').fill('Mein998')
    mgr.get_by_role('button', name='Passwort speichern').click()
    toast(mgr, 'stimmen nicht überein')
    mgr.get_by_label('Neues Passwort wiederholen').fill('Mein999')
    mgr.get_by_role('button', name='Passwort speichern').click()
    toast(mgr, 'Passwort geändert')
    assert psql("select encrypted_password = extensions.crypt('Mein999', encrypted_password) from auth.users where email = 'bmg@x.de'") == 't'
    step('Spieler ändert sein Passwort unter „Mein Verein“')

    # Benachrichtigungen
    q_bmg = "select count(*) from public.%s x join auth.users u on u.id = x.user_id where u.email = 'bmg@x.de'"
    mgr.get_by_role('button', name='Mein Verein').click()
    mgr.locator('.konto-leiste, .pw-box').first.wait_for()
    if mgr.locator('.konto-leiste').count():
        expect(mgr.locator('.kl-btn[data-k=push]')).to_have_class(re.compile(r'\baus\b'))
        expect(mgr.locator('.kl-btn[data-k=push]')).to_have_css('background-color', 'rgb(184, 50, 42)')
    konto(mgr, 'Benachrichtigungen')
    mgr.get_by_role('button', name='Auf diesem Gerät einschalten').click()
    toast(mgr, 'Benachrichtigungen sind auf diesem Gerät eingeschaltet')
    if mgr.locator('.konto-leiste').count():
        expect(mgr.locator('.kl-btn[data-k=push]')).to_have_class(re.compile(r'\ban\b'))
        expect(mgr.locator('#kl-push')).to_be_visible()
    assert psql(q_bmg % 'push_subscriptions') == '1'
    expect(mgr.get_by_label('Neue Registrierung')).to_have_count(0)
    mgr.get_by_label('Neue Zeitung nach der Auswertung').uncheck()
    toast(mgr, 'Ausgeschaltet')
    assert psql("select zeitung from public.push_prefs p join auth.users u on u.id = p.user_id where u.email = 'bmg@x.de'") == 'f'
    mgr.get_by_role('button', name='Testnachricht senden').click()
    toast(mgr, 'Testnachricht ist unterwegs')
    assert psql((q_bmg % 'push_queue') + " and x.kind = 'test'") == '1'
    mgr.screenshot(path=f'{OUT}/35a_benachrichtigungen.png', full_page=True)
    mgr.get_by_role('button', name='Auf diesem Gerät ausschalten').click()
    toast(mgr, 'Auf diesem Gerät ausgeschaltet')
    assert psql(q_bmg % 'push_subscriptions') == '0'
    adm.get_by_role('button', name='Mein Verein').click()
    konto(adm, 'Benachrichtigungen')
    adm.get_by_role('button', name='Auf diesem Gerät einschalten').click()
    toast(adm, 'Benachrichtigungen sind auf diesem Gerät eingeschaltet')
    expect(adm.get_by_label('Neue Registrierung')).to_be_checked()
    step('Benachrichtigungen: einschalten, Arten abwählen, Testnachricht, ausschalten; Admin sieht „Neue Registrierung“')

    # ===== 1.0: Meisterschale, Chat, Rückmeldung, Mitglied löschen, Vereinsübernahme, Passwort vergessen =====
    if adm.locator('#bar nav').get_by_role('button', name='Chat').count():
        adm.get_by_role('button', name='Tabelle').click()
        expect(adm.locator('.steck .schale').first).to_be_visible()
        step('Meisterschale beim amtierenden Meister in der Tabelle')

        mgr.get_by_role('button', name='Chat').click()
        expect(mgr.locator('#chatliste')).to_be_visible()
        expect(mgr.get_by_role('tab', name='Liga')).to_have_count(0)
        mgr.get_by_label('Nachricht').fill('Hallo zusammen!')
        mgr.get_by_role('button', name='Senden').click()
        expect(mgr.locator('#chatliste')).to_contain_text('Hallo zusammen!')
        mgr.get_by_role('button', name='Mein Verein').click()
        adm.get_by_role('button', name='Chat').click()
        expect(adm.locator('#chatliste')).to_contain_text('Hallo zusammen!')
        adm.get_by_label('Nachricht').fill('Hallo Welt!')
        adm.get_by_role('button', name='Senden').click()
        expect(adm.locator('#chatliste')).to_contain_text('Hallo Welt!')
        adm.screenshot(path=f'{OUT}/40_chat.png', full_page=True)
        step('Chat: Welt-Chat für alle (Liga-Chat erst mit mehreren Ligen)')

        # Neue Nachricht: roter Punkt am Reiter Chat, verschwindet nach dem Lesen; eigene Nachrichten zählen nicht
        expect(adm.locator('#bar nav [data-view=chat]')).not_to_have_class(re.compile(r'\bneu\b'))
        mgr.reload()
        mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
        expect(mgr.locator('#bar nav [data-view=chat]')).to_have_class(re.compile(r'\bneu\b'))
        mgr.screenshot(path=f'{OUT}/40a_chat_punkt.png')
        mgr.locator('#bar nav').get_by_role('button', name='Chat').click()
        expect(mgr.locator('#chatliste')).to_contain_text('Hallo Welt!')
        expect(mgr.locator('#bar nav [data-view=chat]')).not_to_have_class(re.compile(r'\bneu\b'))
        mgr.reload()
        mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
        mgr.wait_for_timeout(800)
        expect(mgr.locator('#bar nav [data-view=chat]')).not_to_have_class(re.compile(r'\bneu\b'))
        step('Chat: roter Punkt bei neuen Nachrichten, weg nach dem Lesen')

        mgr.get_by_role('button', name='Mein Verein').click()
        mgr.locator('.konto-leiste').get_by_role('button', name=re.compile('Rückmeldung')).click()
        expect(mgr.locator('.pw-box summary', has_text='Rückmeldung')).to_have_count(0)
        mgr.get_by_label('Was fällt dir auf').fill('Bitte eine Statistik-Seite!')
        mgr.get_by_role('button', name='Abschicken').click()
        toast(mgr, 'Danke!')
        adm.reload()
        adm.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
        expect(adm.locator('#bar nav [data-view=admin]')).to_have_class(re.compile(r'\bneu\b'))
        expect(mgr.locator('#bar nav [data-view=admin]')).to_have_count(0)
        area(adm, 'Rückmeldungen')
        expect(adm.locator('.subnav button', has_text='Rückmeldungen')).to_have_class(re.compile(r'\bneu\b'))
        adm.screenshot(path=f'{OUT}/41a_verwaltung_punkt.png')
        expect(adm.get_by_text('Bitte eine Statistik-Seite!')).to_be_visible()
        adm.get_by_label('erledigt').first.check()
        expect(adm.locator('.fb-erledigt')).to_have_count(1)
        expect(adm.locator('.subnav button', has_text='Rückmeldungen')).not_to_have_class(re.compile(r'\bneu\b'))
        step('Rückmeldung senden, Admin liest und hakt ab')

        gname = psql("select c.name from public.clubs c join auth.users u on u.id = c.manager_id where u.email = 'gina@x.de'")
        area(adm, 'Mitglieder')
        adm.locator('tr', has_text='gina@x.de').get_by_role('button', name='Löschen').click()
        adm.get_by_placeholder('Grund').fill('Test')
        adm.get_by_role('button', name='Endgültig löschen').click()
        toast(adm, 'Gina wurde gelöscht')
        assert psql(f"select manager_id is null from public.clubs where name = '{gname}'") == 't'
        expect(adm.locator('tr', has_text='gina@x.de')).to_have_count(0)
        i_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
        i_ctx.add_init_script(TEST_API)
        ip = i_ctx.new_page(); watch(ip, 'Ida')
        ip.goto(BASE)
        ip.get_by_role('button', name='Passwort vergessen?').click()
        ip.get_by_label('E-Mail').fill('ida@x.de')
        ip.get_by_role('button', name='Ligaleitung benachrichtigen').click()
        toast(ip, 'Die Ligaleitung ist informiert')
        ip.get_by_role('button', name='Zurück zur Anmeldung').click()
        step('Passwort vergessen: Anfrage an die Ligaleitung (unbekannte Adresse, gleiche Antwort)')
        ip.get_by_role('tab', name='Registrieren').click()
        ip.get_by_label('Dein Name in der Liga').fill('Ida')
        ip.get_by_label('E-Mail').fill('ida@x.de'); ip.get_by_label('Passwort').fill('geheim123')
        ip.get_by_role('button', name='Konto anlegen').click()
        ip.get_by_role('button', name='Mein Verein').click()
        ip.locator('li', has_text=gname).get_by_role('button', name='Übernahme beantragen').click()
        toast(ip, 'Antrag gestellt')
        expect(ip.get_by_text('Dein Antrag läuft')).to_be_visible()
        adm.reload(); area(adm, 'Mitglieder')
        adm.locator('tr', has_text='ida@x.de').filter(has=adm.get_by_role('button', name='Annehmen')).get_by_role('button', name='Annehmen').click()
        toast(adm, re.compile('Übernahme bestätigt|Antrag angenommen'))
        ip.reload(); ip.get_by_role('button', name='Mein Verein').click()
        expect(ip.locator('.vbanner h1')).to_have_text(gname)
        ip.screenshot(path=f'{OUT}/41_uebernahme.png', full_page=True)
        step('Mitglied gelöscht, Verein frei; neuer Spieler übernimmt ihn per Antrag')

        area(adm, 'Mitglieder')
        adm.get_by_label('Konto für Admin-Hinweise').select_option(label=f'Ida ({gname})')
        toast(adm, 'Admin-Hinweise gehen jetzt auch an dieses Konto')
        assert psql("select count(*) from public.admin_push_cc x join auth.users u on u.id = x.target_id where u.email = 'ida@x.de'") == '1'
        ip.reload(); ip.get_by_role('button', name='Mein Verein').click()
        konto(ip, 'Benachrichtigungen')
        ip.get_by_role('button', name='Auf diesem Gerät einschalten').click()
        toast(ip, 'Benachrichtigungen sind auf diesem Gerät eingeschaltet')
        expect(ip.get_by_label('Admin-Hinweise: Registrierungen, Vereinsanträge und Rückmeldungen')).to_be_checked()
        expect(ip.locator('#bar nav').get_by_role('button', name='Verwaltung')).to_have_count(0)
        ip.screenshot(path=f'{OUT}/42_admin_hinweise.png', full_page=True)
        adm.get_by_label('Konto für Admin-Hinweise').select_option(label='Niemand')
        toast(adm, 'Admin-Hinweise gehen nur noch an dich')
        assert psql("select count(*) from public.admin_push_cc") == '0'
        step('Admin-Hinweise zusätzlich an ein Spielkonto: einstellen, Spieler sieht Schalter, keine Verwaltung, wieder entfernen')

    # ===== 1.5: Ligen, Spielzeit, Pokal, Liga-Admin, Liga-Chat =====
    if os.environ.get('EXPECT_VERSION') in ('1.5', '2.0'):
        # Ausgangslage: Saison vorbei, genau 8 angemeldete Vereine (kein Freilos, keine KI)
        psql("update public.seasons set status = 'beendet' where status <> 'beendet'")
        psql("update public.periods set status = 'beendet' where status <> 'beendet'")
        psql("update public.clubs set registered = false")
        n_vor = int(psql("select count(*) from public.clubs where not is_ai"))
        for i in range(max(0, 8 - n_vor + 1)):
            psql(f"insert into public.clubs (short_name, name, colors) values ('XT{i}', 'Testklub {i}', '{{#445566}}') on conflict do nothing")
        psql("update public.clubs set registered = true where id in (select id from public.clubs where not is_ai order by (short_name = 'BMG') desc, short_name limit 8)")
        adm.reload()
        area(adm, 'Ligen')
        sysbox = adm.locator('.box', has_text='Ebene')
        sysbox.get_by_label('Neue Liga darunter').fill('2. Chancenliga')
        sysbox.get_by_role('button', name='Liga anlegen').click()
        toast(adm, 'Liga angelegt')
        adm.screenshot(path=f'{OUT}/50_ligen.png', full_page=True)
        area(adm, 'Spielzeit')
        adm.get_by_label('Name').fill('Saison 3')
        adm.get_by_role('button', name='Spielzeit vorbereiten').click()
        toast(adm, 'Spielzeit vorbereitet')
        assert psql("select count(*) from public.season_clubs sc join public.seasons s on s.id = sc.season_id join public.periods p on p.id = s.period_id where p.name = 'Saison 3'") == '8'
        # auf 4/4 ausgleichen: neue Vereine landen unten, also von der volleren Liga in die andere verschieben
        Q = "from public.season_clubs sc join public.seasons s on s.id = sc.season_id join public.leagues l on l.id = s.league_id join public.periods p on p.id = s.period_id join public.clubs c on c.id = sc.club_id where p.name = 'Saison 3'"
        vorher = psql(f"select string_agg(n::text, '/' order by lvl) from (select l.level lvl, count(*) n {Q} group by l.level) z")
        n1 = int(psql(f"select count(*) {Q} and l.level = 1"))
        von, nach, k = (1, '2. Chancenliga', n1 - 4) if n1 > 4 else (2, 'Chancenliga', 4 - n1)
        for cid in [x for x in psql(f"select sc.club_id {Q} and l.level = {von} and c.short_name <> 'BMG' order by c.short_name limit {k}").split('\n') if x]:
            adm.locator(f'#mvc-{cid}').select_option(label=nach)
            toast(adm, 'Verein verschoben')
            adm.wait_for_timeout(300)
        assert psql("select string_agg(n::text, '/' order by lvl) from (select l.level lvl, count(*) n from public.season_clubs sc join public.seasons s on s.id = sc.season_id join public.leagues l on l.id = s.league_id join public.periods p on p.id = s.period_id where p.name = 'Saison 3' group by l.level) z") == '4/4'
        adm.get_by_role('button', name='Spielpläne erstellen').click()
        toast(adm, 'Spielpläne für alle Ligen erstellt')
        adm.screenshot(path=f'{OUT}/51_spielzeit_geplant.png', full_page=True)
        adm.get_by_role('button', name='Alle Ligen starten').click()
        toast(adm, 'Ligen gestartet')
        assert psql("select count(*) from public.seasons s join public.periods p on p.id = s.period_id where p.name = 'Saison 3' and s.status = 'laufend'") == '2'
        assert psql("select count(*) from public.cups c join public.periods p on p.id = c.period_id where p.name = 'Saison 3'") == '1'
        step(f'Spielzeit per Klick: 2. Liga anlegen, vorbereiten (Verteilung {vorher}), Vereine verschieben, Spielpläne aller Ligen, gemeinsamer Start mit Pokal')

        # Pokal-Abgabe als Manager
        mgr.reload()
        pokal_oeffnen(mgr)
        expect(mgr.locator('h1')).to_contain_text('Pokal')
        mgr.get_by_label('Chancen für dieses Spiel').fill('2')
        mgr.get_by_text('Elfmeterschießen festlegen').click()
        mgr.get_by_role('button', name='Leere Felder zufällig füllen').click()
        mgr.get_by_label('Schätzzahl').fill('12,5')
        mgr.screenshot(path=f'{OUT}/52_pokal_abgabe.png', full_page=True)
        mgr.get_by_role('button', name='Pokal-Abgabe speichern').click()
        toast(mgr, 'Pokal-Abgabe gespeichert')
        row = psql("select s.chances || '|' || length(s.shots) || '|' || length(s.dives) || '|' || s.guess from public.cup_submissions s join public.clubs c on c.id = s.club_id where c.short_name = 'BMG'")
        assert row == '2|10|10|12.50', row
        rid = psql("select r.id from public.cup_rounds r join public.cups c on c.id = r.cup_id join public.periods p on p.id = c.period_id where p.name = 'Saison 3' and r.number = 1")
        psql(f"update public.cup_rounds set deadline = now() - interval '1 minute' where id = '{rid}'")
        psql(f"select public._cup_evaluate_round('{rid}')")
        mgr.reload()
        pokal_oeffnen(mgr)
        expect(mgr.locator('.pokal-runde').first).to_contain_text('ausgewertet')
        expect(mgr.locator('.pokal-spiel .erg').first).not_to_have_text('–:–')
        mgr.screenshot(path=f'{OUT}/53_pokal_ergebnis.png', full_page=True)
        step('Pokal: Abgabe mit Chancen, 10 Elfmetern, Torwartsprüngen und Schätzzahl; nach der Auswertung Ergebnisse und Berichte')

        if os.environ.get('EXPECT_VERSION') == '2.0':
            # Supercup: BMG als Meister einsetzen, damit der Manager spielt
            sc = psql("select id from public.supercups order by deadline desc limit 1")
            assert sc, 'kein Supercup angelegt'
            psql(f"update public.supercups set home_club_id = (select id from public.clubs where short_name = 'BMG'), deadline = now() + interval '2 days' where id = '{sc}'")
            psql(f"update public.supercups set away_club_id = (select id from public.clubs where short_name = 'S04') where id = '{sc}' and away_club_id = home_club_id")
            mgr.reload()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').click()
            expect(mgr.locator('#bar nav .tab.on')).to_have_text('Zeitung')
            expect(mgr.locator('#app')).not_to_contain_text('Lädt')
            mgr.locator('#bar nav').get_by_role('button', name='Wettbewerbe').click()
            expect(mgr.locator('#app h1')).to_have_text('Supercup')
            expect(mgr.locator('.wb-nav').get_by_role('button', name='Pokal')).to_be_visible()
            expect(mgr.locator('.sc-legende')).to_contain_text('Manndeckung stoppt Flügel und Mitte')
            mgr.get_by_role('button', name='Supercup-Aufstellung speichern').click()
            toast(mgr, 'Bitte alle 7 Angriffe')
            for i in range(1, 8):
                mgr.locator(f'label[for="a{i}F"]').click()
                mgr.locator(f'label[for="d{i}D"]').click()
            mgr.get_by_label(re.compile('Elfmeter-Joker')).check()
            mgr.get_by_text('Elfmeterschießen festlegen').click()
            mgr.get_by_role('button', name='Leere Felder zufällig füllen').last.click()
            mgr.get_by_label(re.compile('^Schätzzahl')).fill('7,5')
            mgr.screenshot(path=f'{OUT}/60_supercup_abgabe.png', full_page=True)
            mgr.get_by_role('button', name='Supercup-Aufstellung speichern').click()
            toast(mgr, 'Supercup-Aufstellung gespeichert')
            row = psql(f"select attacks || '|' || defenses || '|' || joker || '|' || length(shots) || '|' || guess from public.supercup_submissions where supercup_id = '{sc}' and club_id = (select id from public.clubs where short_name = 'BMG')")
            assert row == 'FFFFFFF|DDDDDDD|true|10|7.50', row
            psql(f"insert into public.supercup_submissions (supercup_id, club_id, attacks, defenses) select id, away_club_id, 'MMMMMMM', 'RRRRRRR' from public.supercups where id = '{sc}'")
            psql(f"update public.supercups set deadline = now() - interval '1 minute' where id = '{sc}'")
            psql(f"select public._supercup_evaluate('{sc}')")
            assert psql(f"select home_goals >= 7 and away_goals = 0 from public.supercups where id = '{sc}'") == 't'
            mgr.reload()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
            mgr.locator('#bar nav').get_by_role('button', name='Wettbewerbe').click()
            mgr.locator('.wb-nav').get_by_role('button', name='Supercup').click()
            expect(mgr.locator('.sc-karte .erg')).not_to_have_text('–:–')
            expect(mgr.locator('.sc-bericht h3')).not_to_be_empty()
            mgr.get_by_text('Spielverlauf').click()
            expect(mgr.locator('.sc-tab tbody tr')).to_have_count(8)
            mgr.screenshot(path=f'{OUT}/61_supercup_ergebnis.png', full_page=True)
            step('Supercup: Reiter Wettbewerbe öffnet den Supercup, Aufstellung mit 7+7, Joker, Elfmeter und Schätzzahl; Ergebnis mit Bericht und Spielverlauf')

            # Champions League: BMG sicher dabei, Lostöpfe ansehen, auslosen, Hinspiel abgeben und auswerten, Rückspiel mit Elfmetern
            cl = psql("select id from public.champions_leagues order by created_at desc limit 1")
            assert cl, 'keine CL angelegt'
            bmg = psql("select id from public.clubs where short_name = 'BMG'")
            if psql(f"select count(*) from public.cl_clubs where cl_id = '{cl}' and club_id = '{bmg}'") == '0':
                psql(f"update public.cl_clubs set club_id = '{bmg}', source = 'meister' where cl_id = '{cl}' and (cl_id, club_id) = (select cl_id, club_id from public.cl_clubs where cl_id = '{cl}' and pot = 1 limit 1)")
            mgr.reload()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
            mgr.locator('#bar nav').get_by_role('button', name='Wettbewerbe').click()
            mgr.locator('.wb-nav').get_by_role('button', name='Champions League').click()
            expect(mgr.locator('#app h1')).to_have_text('Champions League')
            expect(mgr.locator('.cl-toepfe')).to_contain_text('Borussia Mönchengladbach')
            expect(mgr.locator('.cl-toepfe li')).to_have_count(8)
            mgr.screenshot(path=f'{OUT}/62_cl_toepfe.png', full_page=True)
            psql(f"select public._cl_draw_qf('{cl}')")
            r1 = psql(f"select id from public.cl_rounds where cl_id = '{cl}' and number = 1")
            psql(f"update public.cl_rounds set deadline = now() + interval '1 day' where id = '{r1}'")
            mgr.reload()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
            mgr.locator('#bar nav').get_by_role('button', name='Wettbewerbe').click()
            mgr.locator('.wb-nav').get_by_role('button', name='Champions League').click()
            expect(mgr.locator('#cl-abgabe h2')).to_contain_text('Viertelfinale, Hinspiel')
            expect(mgr.locator('#cl-abgabe')).to_contain_text('noch 16 von 16 Chancen')
            expect(mgr.locator('#cl-abgabe')).to_contain_text('erst im Rückspiel')
            expect(mgr.locator('.cl-paarung')).to_have_count(4)
            mgr.get_by_label('Chancen für dieses Spiel').fill('5')
            mgr.get_by_role('button', name='CL-Abgabe speichern').click()
            toast(mgr, 'CL-Abgabe gespeichert')
            assert psql(f"select s.chances from public.cl_submissions s join public.cl_matches m on m.id = s.match_id where m.round_id = '{r1}' and s.club_id = '{bmg}'") == '5'
            psql(f"update public.cl_rounds set deadline = now() - interval '1 minute' where id = '{r1}'")
            psql(f"select public._cl_evaluate_round('{r1}')")
            psql(f"update public.cl_rounds set deadline = now() + interval '2 days' where cl_id = '{cl}' and number = 2")
            mgr.reload()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
            mgr.locator('#bar nav').get_by_role('button', name='Wettbewerbe').click()
            mgr.locator('.wb-nav').get_by_role('button', name='Champions League').click()
            expect(mgr.locator('#cl-abgabe h2')).to_contain_text('Viertelfinale, Rückspiel')
            expect(mgr.locator('.cl-hinspiel')).to_contain_text('Hinspiel: 5:')
            expect(mgr.locator('#cl-abgabe')).to_contain_text('noch 11 von 16 Chancen')
            mgr.get_by_label('Chancen für dieses Spiel').fill('3')
            mgr.get_by_text('Elfmeterschießen festlegen').click()
            mgr.get_by_role('button', name='Leere Felder zufällig füllen').click()
            mgr.get_by_label(re.compile('^Schätzzahl')).fill('20')
            mgr.get_by_role('button', name='CL-Abgabe speichern').click()
            toast(mgr, 'CL-Abgabe gespeichert')
            assert psql(f"select length(s.shots) || '|' || s.guess from public.cl_submissions s join public.cl_matches m on m.id = s.match_id join public.cl_rounds r on r.id = m.round_id where r.cl_id = '{cl}' and r.number = 2 and s.club_id = '{bmg}'") == '10|20.00'
            expect(mgr.locator('.cl-bericht')).to_have_count(4)
            mgr.screenshot(path=f'{OUT}/63_cl_rueckspiel.png', full_page=True)
            step('Champions League: Lostöpfe, Auslosung, Hinspiel-Abgabe mit Budget 16, Auswertung mit Berichten, Rückspiel mit Hinspiel-Ergebnis, Elfmetern und Schätzzahl')

            # Teil C: Hinweise auf Mein Verein, Berichte in der Zeitung, Seite eines Pool-Vereins, Titel
            gast = mgr.locator('.cl-paarung .clublink').filter(has_text='K.I.').first
            gast_name = gast.inner_text().strip()
            gast.click()
            expect(mgr.locator('.vf')).to_contain_text('Internationaler Gast der Champions League')
            expect(mgr.locator('.vf')).to_contain_text('Teilnahme an der Champions League')
            expect(mgr.locator('.vf .ergliste li')).to_have_count(1)
            mgr.screenshot(path=f'{OUT}/64_poolverein.png', full_page=True)
            mgr.locator('#bar nav').get_by_role('button', name='Mein Verein').click()
            expect(mgr.locator('.wb-hinweise')).to_contain_text('Champions League: Viertelfinale, Rückspiel')
            expect(mgr.locator('.wb-hinweise')).to_contain_text('Eingetragen: 3 Chancen')
            mgr.screenshot(path=f'{OUT}/65_hinweise.png')
            mgr.locator('.wb-hinweise').get_by_role('button', name='Ändern').first.click()
            expect(mgr.locator('#cl-abgabe')).to_be_visible()
            mgr.locator('#bar nav').get_by_role('button', name='Zeitung').click()
            expect(mgr.locator('.zeitung')).to_contain_text('Pokal, Champions League und Supercup')
            n_pokal = int(psql("select count(*) from public.cup_reports"))
            expect(mgr.locator('.bericht.intl')).to_have_count(5 + n_pokal)
            assert n_pokal > 0, 'keine Pokalberichte im Testlauf'
            mgr.locator('.bericht.intl').first.scroll_into_view_if_needed()
            mgr.screenshot(path=f'{OUT}/66_zeitung_international.png', full_page=True)
            sc_sieger = psql("select c.name from public.supercups s join public.clubs c on c.id = s.winner_club_id where s.winner_club_id is not null order by s.deadline desc limit 1")
            if sc_sieger:
                mgr.locator('#bar nav').get_by_role('button', name='Tabelle').click()
                mgr.locator('.clublink', has_text=sc_sieger).first.click()
                expect(mgr.locator('.vf')).to_contain_text('Supercup-Sieger')
            assert psql(f"select count(*) from public.clubs where international") != '0'
            mgr.locator('#bar nav').get_by_role('button', name='Tabelle').click()
            expect(mgr.locator('table')).not_to_contain_text(gast_name)
            step('Teil C: Pool-Vereinsseite, CL-Hinweis auf Mein Verein, CL- und Supercup-Berichte in der Zeitung, Supercup-Titel auf der Vereinsseite')

            # Teil D: Verwaltung „Wettbewerbe“
            adm.reload()
            adm.locator('#bar nav').get_by_role('button', name='Zeitung').wait_for()
            adm.get_by_role('button', name='Verwaltung').click()
            adm.locator('.subnav').get_by_role('button', name='Wettbewerbe').click()
            expect(adm.locator('.box h2', has_text='Champions League')).to_be_visible()
            expect(adm.locator('.box', has_text='Champions League').first).to_contain_text('Status: läuft')
            expect(adm.locator('.box', has_text='KI-Pool').locator('tr')).to_have_count(9)
            r3 = psql(f"select id from public.cl_rounds where cl_id = '{cl}' and number = 3")
            neu = psql(f"select to_char((deadline at time zone 'Europe/Berlin') + interval '1 day', 'YYYY-MM-DD') from public.cl_rounds where id = '{r3}'")
            zeile = adm.locator('tr', has_text='Halbfinale, Hinspiel')
            zeile.locator('input[type=date]').fill(neu)
            zeile.get_by_role('button', name='Verschieben').click()
            toast(adm, 'Runde verschoben')
            assert psql(f"select to_char(deadline at time zone 'Europe/Berlin', 'YYYY-MM-DD HH24:MI') from public.cl_rounds where id = '{r3}'") == neu + ' 20:00'
            # falsche Reihenfolge wird abgelehnt
            r5 = psql(f"select to_char((deadline at time zone 'Europe/Berlin') + interval '1 day', 'YYYY-MM-DD') from public.cl_rounds where cl_id = '{cl}' and number = 5")
            zeile = adm.locator('tr', has_text='Halbfinale, Hinspiel')
            zeile.locator('input[type=date]').fill(r5)
            zeile.get_by_role('button', name='Verschieben').click()
            toast(adm, 'Reihenfolge')
            # Pool-Verein bearbeiten: Artikel wird abgeschnitten
            adm.locator('.box', has_text='KI-Pool').locator('tr', has_text='Celtic').get_by_role('button', name='Bearbeiten').click()
            adm.get_by_label('Spitzname ohne Artikel').fill('die Grünweißen')
            adm.get_by_label('im Pool aktiv').uncheck()
            adm.locator('form.wb-pool').get_by_role('button', name='Speichern').click()
            toast(adm, 'Pool-Verein gespeichert')
            assert psql("select nick || '|' || pool_active from public.clubs where short_name = 'CKS'") in ('Grünweißen|false', 'Grünweißen|f'), psql("select nick || '|' || pool_active from public.clubs where short_name = 'CKS'")
            expect(adm.locator('tr', has_text='Celtic')).to_contain_text('pausiert')
            adm.locator('.box', has_text='KI-Pool').get_by_role('button', name='Neuer Pool-Verein').click()
            adm.locator('form.wb-pool input[name=name]').fill('Bayer K.I. Verkusen')
            adm.get_by_label('Kürzel').fill('BKV')
            adm.get_by_label('Spitzname ohne Artikel').fill('Werkself')
            adm.locator('form.wb-pool select[name=genus]').select_option('f')
            adm.locator('form.wb-pool').get_by_role('button', name='Speichern').click()
            toast(adm, 'Pool-Verein gespeichert')
            expect(adm.locator('.box', has_text='KI-Pool').locator('tr')).to_have_count(10)
            assert psql("select international::text || is_ai::text from public.clubs where short_name = 'BKV'") == 'truetrue'
            expect(adm.locator('.box', has_text='Supercup').first).to_contain_text('ausgewertet')
            adm.screenshot(path=f'{OUT}/67_verwaltung_wettbewerbe.png', full_page=True)
            step('Teil D: Verwaltung Wettbewerbe – CL-Runde verschieben (Reihenfolge geschützt), Pool-Verein bearbeiten und pausieren, neuer Pool-Verein, Supercup-Übersicht')

        # Liga-Chat erscheint mit zwei Ligen
        mgr.locator('#bar nav').get_by_role('button', name='Chat').click()
        expect(mgr.locator('.chat-seg').get_by_role('tab', name='Liga')).to_be_visible()
        step('Liga-Chat erscheint, sobald es zwei Ligen gibt')

        # Liga-Admin: Manager eines Vereins der 2. Liga ernennen und einloggen
        la_mail = psql("select u.email from auth.users u join public.clubs c on c.manager_id = u.id join public.season_clubs sc on sc.club_id = c.id join public.seasons s on s.id = sc.season_id join public.leagues l on l.id = s.league_id join public.periods p on p.id = s.period_id where p.name = 'Saison 3' and l.level = 2 limit 1")
        if not la_mail:
            la_mail = 'bvb@x.de'
        la_name = psql(f"select p.display_name from public.profiles p join auth.users u on u.id = p.user_id where u.email = '{la_mail}'")
        area(adm, 'Ligen')
        zeile = adm.locator('tr', has_text='2. Chancenliga')
        zeile.locator('select').select_option(label=la_name)
        zeile.get_by_role('button', name='Ernennen').click()
        toast(adm, 'Liga-Admin ernannt')
        la_ctx = browser.new_context(viewport={'width': 1200, 'height': 900}, locale='de-DE', timezone_id='Europe/Berlin')
        la_ctx.add_init_script(TEST_API)
        lp = la_ctx.new_page(); watch(lp, 'Liga-Admin')
        lp.goto(BASE)
        lp.get_by_label('E-Mail').fill(la_mail); lp.get_by_label('Passwort').fill('x12345')
        lp.get_by_role('button', name='Anmelden').click()
        lp.locator('#bar nav').get_by_role('button', name='Verwaltung').click()
        sid2 = psql("select s.id from public.seasons s join public.leagues l on l.id = s.league_id join public.periods p on p.id = s.period_id where p.name = 'Saison 3' and l.level = 2")
        if lp.locator('#seasonSel').count():
            lp.locator('#seasonSel').select_option(sid2)
        expect(lp.locator('h1')).to_have_text('Verwaltung')
        lp.locator('.subnav').get_by_role('button', name='Liga').click()
        lp.get_by_label('Name').fill('2. Liga Test')
        lp.get_by_role('button', name='Umbenennen').click()
        toast(lp, 'Liga umbenannt')
        assert psql("select count(*) from public.leagues where name = '2. Liga Test'") == '1'
        expect(lp.locator('h1')).to_have_text('Verwaltung')
        expect(lp.locator('.subnav').get_by_role('button', name='Liga')).to_have_count(1)
        lp.reload()
        expect(lp.locator('h1')).to_have_text('Verwaltung')
        expect(lp.locator('.box', has_text='eingefroren seit')).to_contain_text('4 Vereine')
        expect(lp.locator('.subnav').get_by_role('button', name='Mitglieder')).to_have_count(0)
        expect(lp.locator('.subnav').get_by_role('button', name='Spielzeit')).to_have_count(0)
        lp.screenshot(path=f'{OUT}/54_liga_admin.png', full_page=True)
        step(f'Liga-Admin ({la_name}): eigene Verwaltung ohne Mitglieder und Spielzeit, Liga umbenannt')

        # Zweiter Verein in einem anderen Ligasystem
        area(adm, 'Ligen')
        adm.get_by_label('Neues Ligasystem').fill('Kollegenliga')
        adm.get_by_role('button', name='System anlegen').click()
        toast(adm, 'Ligasystem angelegt')
        mgr.reload()
        mgr.locator('#bar nav').get_by_role('button', name='Mein Verein').click()
        mgr.get_by_text('Zweiten Verein beantragen').click()
        sel = mgr.get_by_label('Ligasystem')
        opts = sel.locator('option').all_inner_texts()
        assert opts == ['Kollegenliga'], opts
        mgr.get_by_label('Vereinsname').fill('Kollegen FC')
        mgr.get_by_label('Kürzel (2 bis 5 Zeichen)').fill('kfc')
        mgr.get_by_role('button', name='Antrag stellen').click()
        toast(mgr, 'Antrag gestellt')
        expect(mgr.locator('.box', has_text='Antrag auf zweiten Verein')).to_contain_text('Kollegen FC')
        area(adm, 'Mitglieder')
        antrag = adm.locator('.box', has_text='Anträge auf Vereine').locator('tr', has_text='Kollegen FC')
        expect(antrag).to_contain_text('neuer zweiter Verein')
        antrag.get_by_role('button', name='Annehmen').click()
        toast(adm, 'Antrag angenommen')
        row = psql("select c.short_name || '|' || y.name || '|' || (c.manager_id = (select id from auth.users where email = 'bmg@x.de')) from public.clubs c join public.league_systems y on y.id = c.system_id where c.name = 'Kollegen FC'")
        assert row == 'KFC|Kollegenliga|true', row
        mgr.reload()
        expect(mgr.locator('#clubSel option')).to_have_count(2)
        mgr.locator('#clubSel').select_option(label='KFC')
        expect(mgr.locator('.vbanner-in h1')).to_contain_text('Kollegen FC')
        expect(mgr.get_by_text('Zweiten Verein beantragen')).to_have_count(0)
        mgr.screenshot(path=f'{OUT}/55_zweiter_verein.png', full_page=True)
        mgr.locator('#clubSel').select_option(label='BMG')
        expect(mgr.locator('.vbanner-in h1')).to_contain_text('Mönchengladbach')
        step('Zweiter Verein: neues Ligasystem, Antrag nur für fremdes System, Admin nimmt an, Vereinswechsel oben in der Leiste')

    # Handy: Menü und kompakte Spieltage
    mp.reload()
    expect(mp.locator('#bar nav')).not_to_be_in_viewport()
    mp.locator('button.burger').click()
    expect(mp.locator('#bar nav').get_by_role('button', name='Info')).to_be_in_viewport()
    mp.wait_for_timeout(300)
    mp.screenshot(path=f'{OUT}/35_mobil_menue.png')
    mp.locator('#bar nav').get_by_role('button', name='Spieltage').click()
    expect(mp.locator('#bar.open')).to_have_count(0)
    expect(mp.locator('.paarung .kurz').first).to_be_visible()
    hs = [round(mp.locator('.md-block').nth(2).locator('.paarung').nth(i).bounding_box()['height']) for i in range(2)]
    assert max(hs) < 60, hs
    sw = mp.evaluate('document.documentElement.scrollWidth')
    assert sw <= 391, sw
    mp.screenshot(path=f'{OUT}/36_mobil_spieltage.png', full_page=True)
    if os.environ.get('EXPECT_VERSION', '0.9.7') == '0.9.7':
        mnav(mp, 'Updates')
        expect(mp.locator('.version b')).to_have_text('0.9.7')
    else:
        expect(mp.locator('#bar nav').get_by_role('button', name='Updates')).to_have_count(0)
        expect(mp.locator('.brand .ver')).to_have_text(os.environ.get('EXPECT_VERSION_TEXT', os.environ['EXPECT_VERSION']))
    mp.screenshot(path=f'{OUT}/37_mobil_updates.png', full_page=True)
    step(f'Handy: ☰-Menü mit allen Bereichen, Spieltage einzeilig (Zeilenhöhe {max(hs)} px), Version sichtbar')

    browser.close()

print('\nProbleme:', problems if problems else 'keine')
