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
   - `20261217000000_keepalive.sql`: det dagliga anropet som håller databasen vaken (se *Databasen sover aldrig* nedan)
   - `20261218000000_startlists.sql`: lottning och startlistor (steg 3)
   - `20261219000000_reminders_cash_prizes.sql`: påminnelser, kassa och hemliga specialpriser (steg 4)
   - `20261220000000_fix_where_clause.sql`: rättelse till steg 4 (sparande av mejlinställningar)
   - `20261221000000_green_jackets.sql`: Green Jacket-vinnarna 2020–2026 (kavajen vid namnet)
   - `20261222000000_peters_prizes.sql`: Peters fem specialpriser och statistiken till dem
   - `20261223000000_flight_scores_results.sql`: bollen registrerar poängen, Peter publicerar, WhatsApp-utkast, Unassisted och Most Improved i procent
   - `20261224000000_guests_late_cancel.sql`: gästspelare, sena återbud och ombalansering av bollarna
   - `20261225000000_odd_pairs.sql`: udda antal i lagspel (be om en spelare till, frivillig eller sist anmäld står över)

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
2. **Authentication → Sign In / Providers → Email**: sätt **Email OTP Length** till `6` och **Email OTP Expiration** till `3600` (1 timme). Spara.
3. **Authentication → Emails**: byt ämnesrad och innehåll i **två** mallar mot det i `supabase/templates/magic_link.html`, med ämnesraden `Shaggers – your code / din kod`:
   - **Magic Link**, som skickas varje gång en medlem loggar in.
   - **Confirm signup**, som skickas **första gången** en medlem loggar in. Alla nya medlemmar får den här, så den måste också ändras.

   Mallen innehåller bara en 6-siffrig kod, ingen länk. Medlemmen skriver in koden i appen, och på iPhone sker det i appen på hemskärmen, så att inloggningen hamnar där den ska. Tryck på **Save changes** och ladda om sidan för att kontrollera att ändringen sparades. Mallarna går bara att ändra om du har kopplat en egen e-posttjänst (punkt 4).
4. Supabase egen e-posttjänst klarar bara några få mejl i timmen. Inför skarp drift med 35 medlemmar behöver du koppla en e-posttjänst, till exempel [Resend](https://resend.com) (gratis upp till 3 000 mejl i månaden), under **Authentication → Emails → SMTP Settings**.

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
| 2 | Skriv din e-post och tryck på *Skicka kod*. | Du får ett mejl med en 6-siffrig kod, utan länk. |
| 3 | Skriv in koden och tryck på *Logga in*. | Du hamnar på *Hem*. |
| 4 | Logga in med en adress som inte finns på medlemslistan. | Sidan *Inte medlem än* visas, och inget annat syns. |
| 5 | *Hem*: välj *Tidig start* och tryck på *Ja, jag är med*. | Det står *Du är anmäld · Tidig start*. Swishknappen visas. |
| 6 | Tryck på *Betala 150 kr med Swish* på mobilen. | Swish öppnas med Peters nummer, 150 kr och meddelandet "Shaggers" följt av testomgångens datum, till exempel "Shaggers 20/12". **Avbryt i Swish** så att du inte betalar på riktigt. |
| 7 | Tryck på *Jag har swishat*. | Det står *Markerad som betald – väntar på att Peter verifierar*. |
| 8 | *Hem*: kortet *Logga din poäng* visas för söndagens testomgång. Tryck på det. | Du ser fälten *Lagets poäng*, *Främre 9* och *Bakre 9* (Better Ball). |
| 9 | Skriv till exempel 18 poäng och hcp 14,2 och tryck på *Spara*. | Det står *Väntar på att Peter bekräftar*. |
| 10 | *Schema* | Alla omgångar visas med datum, spelform och starttid. Tryck på en omgång för att se reglerna. |
| 11 | *Profil*: byt språk till English och spara. | Hela appen byter språk. |
| 12 | Lägg appen på hemskärmen (iPhone: Dela → Lägg till på hemskärmen). | Appen öppnas i helskärm med Shaggers-ikonen. |

### Hemskärmen och inloggningen på iPhone

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Ta bort Shaggers från hemskärmen om den finns där. Öppna appens adress i **Safari**. | En guide med bilder visar hur du lägger appen på hemskärmen, och att notiser kräver det. Inloggningsformuläret syns inte. |
| 2 | Följ guiden. | Shaggers-ikonen ligger på hemskärmen. |
| 3 | Öppna appen från hemskärmen. Skriv din e-post, tryck på *Skicka kod*, byt till Mail och skriv in koden. | Du hamnar på *Hem*. Banderollen *Lägg appen på hemskärmen* syns inte. |
| 4 | Stäng appen helt och öppna den igen nästa dag. | Du är fortfarande inloggad. |
| 5 | Öppna adressen i Safari, tryck på *Logga in i webbläsaren i stället* och logga in. | På *Hem* syns banderollen *Lägg appen på hemskärmen*. |
| 6 | Öppna adressen i Gmail-appen eller Chrome på iPhone. | Guiden börjar med steget *Öppna sidan i Safari* och en knapp som kopierar adressen. |

Bekräfta poängen så att de syns i *Min säsong* och *Topplista*. Adminappen
gör det i steg 2. Till dess kan du göra det i SQL Editor:

```sql
update scores set status = 'confirmed';
```

Ta bort testdatan med `supabase/snippets/03_remove_test_rounds.sql`.

### Databasens säkerhetstester

`supabase/tests/security_test.sql` innehåller cirka 70 kontroller, till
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

## Inloggning som håller hela vintern

- Inloggningen görs med en 6-siffrig kod som **kontrolleras på servern**. Servern sparar inloggningen i en kaka som lever i 400 dagar.
- Safari raderar kakor som sidans egen JavaScript har skrivit efter 7 dagar utan besök, men inte kakor som servern sätter. Därför sätter servern om inloggningskakan vid varje besök (`src/lib/supabase/proxy.ts`).
- Supabase låter inloggningen leva tills medlemmen loggar ut. Inställningarna *Time-box user sessions* och *Inactivity timeout* under **Authentication → Sessions** ska vara avstängda, och det är de som standard.

## Databasen sover aldrig

Supabase gratisplan pausar projektet efter ungefär en vecka utan aktivitet. För att det inte ska hända under lågsäsongen anropar Vercel `https://shaggers.vercel.app/api/keepalive` **en gång om dagen, året runt** (se `crons` i `vercel.json`). Anropet skriver en tidsstämpel i tabellen `keepalive`.

- **Kontrollera** att anropet går: kör `select * from keepalive;` i Supabase SQL Editor. `pinged_at` ska vara från det senaste dygnet och `ping_count` ska öka med 1 per dag. I Vercel syns jobbet under **Settings → Cron Jobs**, där du också kan trycka på **Run** för att testa.
- **Valfritt skydd:** lägg in miljövariabeln `CRON_SECRET` (en lång slumpmässig text) i Vercel-projektet **shaggers**. Då skickar Vercel den automatiskt, och ingen annan kan anropa adressen. Utan variabeln fungerar anropet ändå. Det är ofarligt, eftersom det bara skriver en tidsstämpel.

## Så testar du steg 3 (lottning och startlistor)

**Så fungerar lottningen**
- Fyrbollar så långt det går, resten trebollar. **Trebollarna går ut först.** Exempel: 14 spelare blir 3 + 3 + 4 + 4.
- De som önskat **tidig start** hamnar i de första bollarna och de som önskat **sen start** i de sista.
- Inom det **blandas** spelarna: lottningen väljer, bland 60 försök, det där spelarna har spelat minst med varandra tidigare under säsongen.
- Lagspel (Greensome, Better Ball): varje boll delas i lag A och lag B. Blir det ett jämnt antal över blir det en tvåboll (ett lag) först.
- Lottningen görs **automatiskt** tidigt på morgonen efter att anmälan har stängt, alltså fredag morgon. Den görs av samma dagliga anrop som håller databasen vaken. Admin kan också lotta själv.
- Medlemmarna ser startlistan först när admin har **publicerat** den.
- Efter anmälningsstoppet kan en medlem anmäla sig **sent** om någon boll har färre än 4 spelare. Medlemmen hamnar då direkt i den bollen.

**Testa**

Kör först `supabase/snippets/02_test_rounds.sql` igen om testomgångarna är borttagna. Ändra sedan anmälningsstoppet för den kommande testomgången i adminappen (*Ronder → omgången → Ändra*) till en tid som redan har passerat.

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Anmäl dig i medlemsappen innan du ändrar anmälningsstoppet. Lägg till några fler med *Anmäl en medlem* i adminappen, gärna någon med önskemål om tidig eller sen start. | Alla syns under *Anmälningar*. |
| 2 | Adminappen: öppna omgången och tryck på *Startlista*, sedan på *Lotta*. | Bollar med starttider visas, trebollarna först. Tidiga önskemål ligger först och sena sist. Medlemsappen visar fortfarande ingen startlista. |
| 3 | Flytta en spelare till en annan boll och tryck på *↑ Tidigare* på en boll. | Listan och starttiderna ändras. |
| 4 | Tryck på *Publicera för medlemmarna*. | Medlemsappen visar *Din starttid* på *Hem* och hela startlistan på omgångens sida, med din boll markerad. |
| 5 | Logga in i medlemsappen som någon som inte är anmäld och öppna omgången. | Rutan *Sen anmälan* visas. Den som anmäler sig hamnar direkt i en boll med plats. När alla bollar har 4 spelare visas *Tyvärr är alla bollar fulla*. |
| 6 | Vercel → **shaggers → Settings → Cron Jobs → Run**. | Svaret visar `rounds_drawn`. Omgångar vars anmälan har stängt och som inte har lottats lottas då. |

Lottningens egna tester finns i `supabase/tests/startlist_test.sql`. Kör den på samma sätt som säkerhetstesterna, men på en nyss återställd testdatabas.

## Så testar du steg 4 (påminnelser, kassa, hemliga priser)

**Så fungerar påminnelserna**
- Var 15:e minut anropar databasen själv medlemsappen (`/api/jobs`) med en hemlig nyckel. Det görs med Supabase-tilläggen `pg_cron` och `pg_net`, som finns på gratisplanen. Medlemsappen frågar databasen vem som ska få vad. Den skickar en **notis** till varje telefon där medlemmen har slagit på notiser, och annars ett **mejl**.
- Meddelanden: anmälningspåminnelse 1 och 2 (till dem som inte har svarat, som standard onsdag 18:00 och torsdag 17:00), Swish på speldagen 09:00 (till anmälda som inte har markerat betalt), årsavgiften (14 dagar innan sista dag, annars 15 mars), *startlistan är klar* och *startlistan är ändrad* (bara till spelarna i den boll som har ändrats). Alla tider ställs in i adminappen.
- Allt som skickas loggas, så ingen får samma meddelande två gånger.
- **Läget är AV från början.** Ingen medlem får något förrän du själv väljer *Alla medlemmar*. Läget *Bara admins* skickar bara till admins, alltså bara till dig.
- Hemligheterna (nyckeln, pushnycklarna och mejllösenordet) ligger i tabellen `app_private`, som ingen app-användare kan läsa.

**Kassa:** adminappen → *Avgifter* → *Kassaöversikt*. Där visas årsavgifter, varje omgångs pott och vinnare, grillkassan och utgifter.

**Hemliga specialpriser:** adminappen → *Översikt* → *Specialpriser*. Sidan visar priserna och statistik per medlem: spelade rundor, bästa och sämsta 9, bästa 18, vinster med mera. Medlemsappen innehåller ingenting om dem, och databasen visar 0 rader för en medlem.

**Testa**

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Kör migrationen `20261219000000_reminders_cash_prizes.sql` i SQL Editor. | *Success*. Om det står att `pg_cron` eller `pg_net` saknas: **Database → Extensions**, slå på båda och kör filen igen. |
| 2 | Adminappen → *Inställningar* → *Påminnelser*. | *Status* visar att schemat var 15:e minut är igång. |
| 3 | Fyll i *Mejl för påminnelser*: Gmail-adressen och samma applösenord som i Supabase SMTP. Spara. | *Lösenordet sparat* visas. |
| 4 | Tryck på *Skicka ett test till mig*. | Ett mejl *Test från Shaggers* kommer, eftersom du inte har notiser än. |
| 5 | Öppna medlemsappen **från hemskärmen** → *Profil* → *Slå på notiser* → *Tillåt*. Tryck sedan på *Skicka ett test till mig* i adminappen igen. | En notis visas på telefonen. När du trycker på den öppnas appen. Adminappen visar *(notis)*. |
| 6 | Välj *Bara admins (test)* och spara. Publicera en startlista där du är med och vänta 5 till 20 minuter. | Notisen *Startlistan är klar* med din boll och tid. Flytta dig sedan till en annan boll. Inom 20 minuter kommer *Startlistan är ändrad*. |
| 7 | *Senaste meddelanden* längst ner på sidan. | Allt som har skickats syns, med kanal. Misslyckade visas i rött med orsak. |
| 8 | Logga in i medlemsappen som en vanlig medlem. | Det finns inga priser och ingen kassa någonstans. |

Testerna finns i `supabase/tests/reminders_test.sql` (57 kontroller). Kör dem på en nyss återställd testdatabas.

## Så testar du poäng per boll och publicering

**Så fungerar det**
- Efter rundan registrerar **en spelare i bollen** poängen för hela bollen, direkt från Golf Gamebook eller scorekortet. Oftast är det den som står först i bollen, som har märket *brukar registrera*. HCP är siffran Gamebook visar bredvid namnet. I lagspel (Greensome, Better Ball) finns ett fält per lag.
- Alla i bollen kan rätta tills Peter har bekräftat. Den vars poäng har registrerats av någon annan får en notis: *Stämmer din poäng?*
- Adminappen → omgången visar vilka bollar som är klara, vilka som inte har swishat före start, och knappen **Bekräfta alla och publicera**. Avdraget för sen Swish ges automatiskt om rutan är ikryssad, och kan tas bort per spelare.
- Efter publiceringen får alla medlemmar en notis med vinnaren, resultatet syns på omgången i medlemsappen, och adminappen visar ett **utkast till WhatsApp**. Det går att ändra, kopiera eller dela direkt till gruppen.
- Alla poäng räknas till Green Jacket (bästa 10), även lagpoäng.
- **Unassisted** = alla poäng från spelformer markerade *Unassisted* (Stableford, Röd tee och Vit tee från början). Det ställs in per spelform.
- **Most Improved** = sänkningen av handicapet i procent av start-handicapet. Fyll gärna i exakt handicap från Min Golf under *Specialpriser*. Annars används första och sista HCP som registrerats med en poäng.

**Testa**

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Kör `20261223000000_flight_scores_results.sql` i SQL Editor. | *Success* |
| 2 | Adminappen → en omgång som redan är spelad → *Startlista*: lotta och publicera med dig själv i en boll. | Startlistan är publicerad. |
| 3 | Medlemsappen → samma omgång. | Kortet *Poäng för din boll* med alla i din boll. Fyll i poäng och tryck *Spara poängen*. |
| 4 | Adminappen → omgången. | Din boll har ✅, och *Publicera resultatet* visar knappen. |
| 5 | Tryck *Bekräfta alla och publicera*. | Poängen blir bekräftade, och *Inlägg till WhatsApp* visas. Tryck *Dela till WhatsApp*: WhatsApp öppnas med texten, och du väljer själv chatt (skicka den till dig själv). |
| 6 | Medlemsappen → omgången. | *Resultat* visas, med din rad markerad. |
| 7 | Rensa testet: adminappen → omgången → *Ta tillbaka publiceringen*, och ta bort testpoängen. | |

Testerna finns i `supabase/tests/flight_scores_test.sql` (55 kontroller).

---

## Så testar du gäster, sena återbud och ombalansering

**Så fungerar det**
- **Gäster** läggs till av Peter i adminappen → omgången → *Gästspelare*: skriv ett namn (och gärna HCP), eller välj en tidigare gäst. En gäst sparas som en *inaktiv* person med märket gäst. Gäster syns aldrig bland medlemmarna, får inga notiser och räknas aldrig till Green Jacket eller specialpriserna, men kan vinna dagen och potten. Lägger Peter till gästen efter lottningen hamnar gästen direkt i en boll med plats.
- **Sent återbud**: efter att anmälan har stängt ser en anmäld medlem *Kan du inte komma ändå? Lämna återbud* (fram till första start). Medlemmen tas bort från startlistan, märks *sent återbud*, och admin får en notis (när påminnelser är på).
- **Trebollarna först**: när någon läggs till efter lottningen hamnar spelaren i den *sista* trebollen (3,3,3 → 3,3,4), så trebollarna fortfarande går ut först. Om bollarna inte längre stämmer med antalet spelare (t.ex. 2,3,4 efter två återbud) visar startlistan i adminappen en varning och knappen **Balansera om bollarna**. Den flyttar så få spelare som möjligt, lägger de minsta bollarna först och jämnar ut lagen i lagspel.
- Tar Peter bort någon med ✕ i adminappen blir det ingen notis (han vet redan om det).

**Testa**

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Kör `20261224000000_guests_late_cancel.sql` i SQL Editor. | *Success* |
| 2 | Adminappen → en kommande omgång → *Gästspelare*: skriv *Testgäst* och tryck *Lägg till gästen*. | *Testgäst (gäst)* står bland anmälningarna. Under *Medlemmar* syns gästen inte. |
| 3 | *Startlista* → lotta. | Gästen har en boll, trebollarna står först. |
| 4 | Ta bort två spelare ur samma boll med ✕ på omgången. | Startlistan visar varningen och *Balansera om bollarna*. Tryck: bollarna blir rätt igen. |
| 5 | Rensa: ta bort gästen och testanmälningarna (ett SQL-kommando finns i chatten). | |

Testerna finns i `supabase/tests/guests_test.sql` (40 kontroller).

---

## Udda antal i lagspel (Greensome, Better Ball …)

**Så fungerar det**
- Sent återbud och att stå över kostar inget: bara de som spelar betalar och räknas i potten. Har någon redan swishat visar adminappen *Swisha tillbaka*.
- I lagspel kan en anmäld medlem trycka *Jag kan stå över om det behövs*.
- Blir det udda visar adminappen → omgången ett gult kort:
  1. **Be om en spelare till**: ett färdigt WhatsApp-inlägg ("Guys, we need one more player …") och/eller en notis till alla medlemmar som inte är anmälda. Notisen går bara ut så länge antalet är udda.
  2. **Någon står över**: förslaget är en frivillig, annars den som anmälde sig sist. *Låt X stå över* tar bort spelaren ur startlistan, balanserar om bollarna, och spelaren får en notis och behöver inte betala.
- Vid lottning med udda antal i lagspel blir det bara **en** spelare utan partner (9 spelare = 2,3,4), inte tre.

**Testa**

| # | Gör så här | Det här ska hända |
|---|---|---|
| 1 | Kör `20261225000000_odd_pairs.sql` i SQL Editor. | *Success* |
| 2 | Adminappen → en kommande omgång → *Redigera*: välj Greensome. Anmäl 5 medlemmar. | Det gula kortet *Udda antal i lagspel (5 spelare)* visas. |
| 3 | Tryck *Låt X stå över*. | Kortet försvinner, X står som *står över*. |
| 4 | Rensa (SQL i chatten) och byt tillbaka spelformen. | |

Testerna finns i `supabase/tests/odd_pairs_test.sql` (25 kontroller).

## Topplistan: hela tabellen eller bara egen poäng, och idéer & önskemål

- Kör `20261226000000_leaderboard_mode_wishes.sql` i SQL Editor.
- Adminappen → *Inställningar* → *What members see in the leaderboard*: **hela tabellen** (standard) eller **bara egen poäng**. I läget "bara egen" visar medlemsappens *Topplista* bara medlemmens egen Green Jacket-summa (och vinnarlistan). Databasen själv lämnar då inte ut andras rader till medlemmar; admins ser alltid allt.
- Knappen **💡 Idea or wish?** längst ner på varje sida i adminappen leder till *Ideas & wishes*. Meddelandena sparas i tabellen `wishes`, som bara admins kan läsa.
- Testerna finns i `supabase/tests/leaderboard_wishes_test.sql` (9 kontroller).

## Övningsomgångar (för att prova appen innan säsongen)

- `supabase/practice/practice_setup.sql` skapar två omgångar som heter **PRACTICE – …** (en för anmälan och startlista, en för poäng och resultat). Kräver att Peter redan finns som admin.
- `supabase/practice/practice_cleanup.sql` tar bort dem igen, inklusive gäster och eventuella "Practice Player"-medlemmar.
- Ha påminnelser på *Only admins (test)* eller *Nobody (off)* medan någon övar, så går inget ut till medlemmarna.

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
3. ✅ Lottning av bollar och startlistor
4. ✅ Påminnelser (push och e-post), kassa och specialpriser
