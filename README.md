# Shaggers ⛳

Medlemsappen för golfgänget Shaggers: anmälan, Swish, poäng och topplista.
Appen är en PWA, alltså en webbsida som kan läggas på mobilens hemskärm och
fungera som en app. Engelska och svenska.

Det här repot innehåller också den **gemensamma backenden** (databasschema,
säkerhetsregler och senare påminnelserna). Den används även av adminappen
i repot [`shaggers-admin`](https://github.com/fredrikakerlind-swe/shaggers-admin).

## Teknik i korthet

| Del | Vad | Varför |
|---|---|---|
| [Next.js](https://nextjs.org) | Själva appen (React) | Ett vanligt och väldokumenterat ramverk |
| [Supabase](https://supabase.com) | Inloggning, databas (Postgres) och schemalagda jobb | Gratisnivån räcker gott för 35 medlemmar |
| [Vercel](https://vercel.com) | Drift (lägger ut appen på en webbadress) | Gratis, kopplas direkt till GitHub |
| Tailwind CSS | Utseende | Mobilen först |

```
shaggers/
├── src/app/              sidorna (Hem, Schema, Min säsong, Topplista, Profil)
├── src/components/       återanvändbara delar (anmälan, Swish, poäng)
├── src/lib/              koppling till Supabase, språk (i18n), hjälpfunktioner
├── public/               ikoner och service worker (PWA)
└── supabase/
    ├── migrations/       databasschemat, körs i ordning
    ├── snippets/         SQL för första admin och testdata
    ├── templates/        e-postmall för inloggning
    └── tests/            säkerhetstester för databasen
```

## Säkerhet: vem får göra vad?

Allt viktigt kontrolleras **i databasen** med Row Level Security, inte bara i appen:

- Bara personer på medlemslistan ser något alls. Den som loggar in med en okänd adress får beskedet "Inte medlem än".
- Medlemmar ser varandras namn men inte varandras e-post, telefon eller betalningar.
- Du kan bara anmäla dig själv, och bara fram till torsdag kl 20.00. Tiden går att ställa in per säsong.
- "Jag har swishat" kan bara markeras som *verifierat* av en admin. Beloppet hämtas alltid från säsongens inställningar.
- Inrapporterade poäng räknas först när admin har bekräftat dem. Efter bekräftelsen kan medlemmen inte ändra dem.
- Bara en admin kan ge någon adminbehörighet, och det måste alltid finnas minst en admin.

---

## Kom igång (en gång)

### 1. Skapa ett Supabase-projekt

1. Gå till https://supabase.com och logga in med ditt GitHub-konto.
2. Klicka på **New project**. Namn: `shaggers`. Region: **North EU (Stockholm)**. Välj ett databaslösenord och spara det i din lösenordshanterare.
3. Vänta tills projektet har startat (cirka 1 minut).

### 2. Lägg in databasschemat

Det enklaste är via webben:

1. Öppna **SQL Editor** i Supabase.
2. Kör filerna i mappen `supabase/migrations/` **en i taget, i namnordning**: öppna filen här på GitHub, kopiera allt, klistra in i en ny flik och klicka på **Run**.
   - `20261210000000_initial_schema.sql`: tabeller och säkerhetsregler
   - `20261210000100_formats_and_2026_schedule.sql`: spelformer och 2026 års schema. Om Supabase varnar för RLS väljer du **Run and enable RLS**, eftersom varningen är ett falskt alarm.
   - `20261211000000_admin_helpers.sql`: funktioner som adminappen använder

   När en ny fil dyker upp i mappen senare kör du bara den nya filen.
3. Öppna `supabase/snippets/01_add_first_members.sql`. Byt ut e-postadresserna och Swishnumret, klistra in och kör.

<details><summary>Alternativ för den som vill använda terminalen</summary>

```bash
npx supabase login
npx supabase link --project-ref <ditt-projekt-id>
npx supabase db push        # kör alla nya migreringar
```
</details>

### 3. Ställ in inloggningen i Supabase

1. **Authentication → URL Configuration**
   - *Site URL*: appens adress, till exempel `https://shaggers.vercel.app` (fylls i efter steg 4).
   - *Redirect URLs*: lägg till `https://shaggers.vercel.app/**`, `https://shaggers-admin.vercel.app/**` och `http://localhost:3000/**`.
2. **Authentication → Emails → Magic Link**: byt ämnesrad och innehåll mot det i `supabase/templates/magic_link.html`. Mallen visar både en länk och en kod. Koden behövs på iPhone när appen ligger på hemskärmen, eftersom länken då öppnas i Safari i stället för i appen. Länken i mallen fungerar oavsett vilken webbläsare eller enhet mejlet öppnas på, vilket behövs när adminappen skickar inloggningsmejl till nya medlemmar. Mallen går bara att ändra om du har kopplat en egen e-posttjänst (punkt 3).
3. Supabase egen e-posttjänst klarar bara några få mejl i timmen. Inför skarp drift med 35 medlemmar behöver du koppla en e-posttjänst, till exempel [Resend](https://resend.com) (gratis upp till 3 000 mejl i månaden), under **Authentication → Emails → SMTP Settings**.

### 4. Lägg ut appen på Vercel

1. Gå till https://vercel.com och logga in med GitHub.
2. Klicka på **Add New → Project**, välj repot **shaggers** och klicka på **Import**.
3. Under **Environment Variables** lägger du in två värden. Du hittar dem i Supabase under **Connect** längst upp, eller under **Project Settings → API Keys**:
   - `NEXT_PUBLIC_SUPABASE_URL`, till exempel `https://abcd1234.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, nyckeln som börjar med `sb_publishable_`. Den äldre *anon*-nyckeln fungerar också.

   Har du kopplat Supabase via Vercels integration (**Storage** eller **Integrations → Supabase**) skapas variablerna automatiskt, bland annat `NEXT_PUBLIC_SUPABASE_URL` och `NEXT_PUBLIC_SUPABASE_ANON_KEY`. De visas med **Manage Connection** och kan inte ändras för hand. Appen läser båda namnen, så du behöver inte lägga till något själv.
4. Klicka på **Deploy**. Efter ungefär en minut får du en adress, till exempel `https://shaggers.vercel.app`. Byt namn på projektet under Settings om du vill ha en annan adress.
5. Gå tillbaka till Supabase och fyll i adressen som *Site URL* (se steg 3).

Varje gång ny kod hamnar på `main` i GitHub lägger Vercel automatiskt ut den nya versionen.

> Publishable-nyckeln är gjord för att synas i webbläsaren. Den ger bara det som säkerhetsreglerna i databasen tillåter. Lägg däremot **aldrig** *secret*- eller *service_role*-nyckeln i appen.

### 5. Köra appen på din egen dator (valfritt)

Kräver [Node.js](https://nodejs.org) version 20 eller senare.

```bash
git clone https://github.com/fredrikakerlind-swe/shaggers.git
cd shaggers
npm install
cp .env.example .env.local   # fyll i samma två värden som i Vercel
npm run dev                  # öppna http://localhost:3000
```

---

## Så testar du steg 1 (medlemsappen)

Säsongen 2026 är slut, så lägg först in två testomgångar. Kör
`supabase/snippets/02_test_rounds.sql` i SQL Editor, men byt först ut
e-postadressen längst ner mot din egen. Då får du en omgång som spelades i
söndags (Better Ball) och en om ungefär två veckor (Stableford).

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Öppna appens adress på mobilen. | Inloggningssidan visas på svenska eller engelska, beroende på mobilens språk. |
| 2 | Skriv din e-post och tryck på *Skicka inloggningslänk*. | Du får ett mejl med en länk och en kod. |
| 3 | Tryck på länken, eller skriv in koden. | Du hamnar på *Hem*. |
| 4 | Logga in med en adress som inte finns på medlemslistan. | Sidan *Inte medlem än* visas, och inget annat syns. |
| 5 | *Hem*: välj *Tidig start* och tryck på *Ja, jag är med*. | Det står *Du är anmäld · Tidig start*. Swishknappen visas. |
| 6 | Tryck på *Betala 150 kr med Swish* på mobilen. | Swish öppnas med Peters nummer, 150 kr och meddelandet "Shaggers" följt av testomgångens datum, till exempel "Shaggers 20/12". **Avbryt i Swish** så att du inte betalar på riktigt. |
| 7 | Tryck på *Jag har swishat*. | Det står *Markerad som betald – väntar på att Peter verifierar*. |
| 8 | *Hem*: kortet *Logga din poäng* visas för söndagens testomgång. Tryck på det. | Du ser fälten *Lagets poäng*, *Främre 9* och *Bakre 9* (Better Ball). |
| 9 | Skriv till exempel 18 poäng och hcp 14,2 och tryck på *Spara*. | Det står *Väntar på att Peter bekräftar*. |
| 10 | *Schema* | Alla omgångar visas med datum, spelform och starttid. Tryck på en omgång för att se reglerna. |
| 11 | *Profil*: byt språk till English och spara. | Hela appen byter språk. |
| 12 | Lägg appen på hemskärmen (iPhone: Dela → Lägg till på hemskärmen). | Appen öppnas i helskärm med Shaggers-ikonen. |

Bekräfta poängen så att de syns i *Min säsong* och *Topplista*. Adminappen
gör det i steg 2. Till dess kan du göra det i SQL Editor:

```sql
update scores set status = 'confirmed';
```

Ta bort testdatan med `supabase/snippets/03_remove_test_rounds.sql`.

### Databasens säkerhetstester

`supabase/tests/security_test.sql` innehåller cirka 50 kontroller, till
exempel att en medlem inte kan göra sig själv till admin eller verifiera sin
egen betalning. Kör dem på en **lokal testdatabas**, aldrig i det skarpa
projektet (de skapar testmedlemmar):

```bash
npx supabase start   # kräver Docker
npx supabase db reset
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f supabase/tests/security_test.sql
```

Varje rad ska börja med `PASS`.

---

## Hur adminappen kopplas till samma databas

Adminappen (`shaggers-admin`) har ingen egen databas. Den läggs ut som ett
**eget projekt i Vercel**, men med **samma två miljövariabler**
(`NEXT_PUBLIC_SUPABASE_URL` och `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`) som
pekar på samma Supabase-projekt. Alla ändringar av databasen görs som nya
filer i `supabase/migrations/` här i repot.

Adminbehörigheten sitter i kolumnen `members.is_admin`, och databasen
kontrollerar den med funktionen `is_admin()`. Även om någon tar sig in på
adminappens adress får de inte läsa eller ändra något som kräver admin.

## Byggordning

1. ✅ Databas och medlemsapp, första version
2. ✅ Adminapp, första version (säsonger, schema, anmälningar, betalstatus, poäng, medlemmar, inställningar)
3. Lottning av bollar och startlistor
4. Påminnelser (push och e-post), kassa och specialpriser
