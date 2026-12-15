# Zakat on recorded cash (method `PS-CASH-V2`)

A personal report in **Reports → Zakat** that works out Zakat on the cash a
user records in Sure, in a saved calculation currency, with each account's
share, the debts due on the date, a dated Nisab and the Hijri Hawl. Every
figure is explained, and the report recalculates after the ledger changes,
including backdated edits and CSV imports.

> **What the product claims.** "An estimate of Zakat based on the Palestinian
> official and independent sources cited for each rule, within the cases and
> assumptions shown." It is not a fatwa, not an official calculation, not
> approved by the Ministry of Awqaf, and not a clone of any Ministry
> calculator. Sure does not hold a current universal Nisab: the 23 Feb 2026
> announcement is used only for its own season, and every other date is an
> estimate from a dated gold price.

| | |
|---|---|
| Method | `PS-CASH-V2` (internal; shown only under **Inputs and methodology → See inputs and sources**, stored with each report). Reports saved under `PS-CASH-V1` are converted on their next read (§10). |
| Research reference | [`PS_Sure_Zakat_Research_AR_v0.4.md`](PS_Sure_Zakat_Research_AR_v0.4.md), revision `PS-ZAKAT-SOURCES-0.4` (Arabic, unchanged). It stays the foundation for the Palestinian method and the limits of each rule; §1 below lists where V2 goes beyond its P0 scope. |
| Live-demo runbook | [`demo-runbook.md`](demo-runbook.md) |
| Branch base | `we-promise/sure@fc0565524` |

Section numbers (§) point into the research reference; rule codes (R01…) and
source codes (S03…) are its own.

---

## 1. What changed from the research's P0 scope

The upgrade brief set a new product direction. Each change below keeps the
research's rule and only widens what Sure reads or asks.

| Research P0 (§) | V2 | Why it is still within the rule |
|---|---|---|
| One currency only; mixed currencies blocked (§7.1, §13) | Every account keeps its own currency; each eligible amount is converted to the assessment currency at a dated quote, summed unrounded, then compared and rounded once | Conversion is a separate, dated, traceable step (§4 below); a missing, stale or later-dated rate never counts, and never becomes 1 |
| The user enters the Nisab (§5.2) | Official publication when its own context covers the date; otherwise **85 g × a dated 24k gold price in JOD** from the Palestine Monetary Authority. The user cannot set their own figure | R01/S05 define the Nisab by 85 g of gold. A gold-based figure is labelled an estimate and keeps the result an estimate (§5.2's "estimated Nisab" row) |
| The user enters the Hawl start and the Gregorian date of the lunar anniversary (§6.2) | **Sure takes the Hawl from its dated records**: it starts the first day the user's recorded money (and anything held for sale) reached that day's Nisab, after the last day it was all gone, and completes one Hijri year later (§6). The user only corrects the local Hijri calendar | R02, R15: lunar year, the two ends count, total depletion restarts it. Sure's entries carry the date the money entered the account, so the records are the evidence |
| Full ownership confirmed for the whole report (§7.1) | A dated share per account, typed as a percentage **or** as an amount in the assessment currency (the other is worked out on the server) | §7.1 already points to a dated real share for partial ownership; sharing in Sure is never ownership |
| Restricted funds or mixed interest → review (§7.1) | Money that isn't the user's is excluded through their share; unseparated interest in their share is left out when they give the amount | S21 separates principal from explicit interest; §7.1 separates money held for others, which the share now carries |
| Cash only; property and vehicles out of scope (§7.3) | **Properties** section: each property or vehicle is held for personal use, rented out, used for work, or held for sale; only stock held for sale counts, at the user's share of its dated valuation in Sure | R05, R06 (S07, S08): personal and rental assets and operating equipment are excluded; trade goods are valued at market |
| One debt total typed by the user (§8.2) | Credit-card bills due and unpaid on the date are read from Sure; loans and other liabilities ask only for the installment that was due; the user can add other dated debts in any currency | R03/S04: only debt already due counts. Never a whole loan balance, a future payment or a paid bill (§7) |
| Report-wide re-confirmation after any change (§6.2, §10) | Confirmations are scoped: coverage and debts to the report date and the accounts/debts they covered, a share to its date | §6.2 asks to re-confirm "the affected fields"; V2 asks for exactly those |

Every answer is a definite one: there is no "Not sure" option. Until an
answer is given the report shows **Review needed** with a button to give it.

---

## 2. Sources and who said what

| Body | Status | Used for |
|---|---|---|
| **Palestinian Dar al-Ifta** and the **Higher Fatwa Council** | Official Palestinian fatwa authority (S00) | Nisab valued in gold and the 2026 announcement (S03, S05); lunar Hawl, end-of-Hawl wealth and the 2.5% rate (S04, S06); due versus deferred debt (S04); explicit riba interest is not the owner's wealth (S21) |
| **Islamic Council for Fatwa in the Palestinian interior**, Fatwa Bank item 189 | An **independent** scholarly body (S15) | The cash Hawl rule: the two ends count, a dip keeps the due date, total depletion is the exception (R15) |
| Al-Tawalbeh (2021), IUG Journal (S20) | Academic study | A new Hawl starts when Nisab is reached again after total depletion |
| **Palestine Monetary Authority** (via Frankfurter) | Central bank; dated middle rates | Exchange rates into JOD and the JOD gold price (§4) — data, not a ruling |
| Dar al-Ifta, Fatawa vol. 6, pp. 65–69 (S07) and Israa magazine no. 116, p. 55 (S22) | Official Palestinian publications | Gold and jewelry, land, homes, rentals, shops and equipment; the 85 g gold and 595 g silver thresholds (§6a, §6b) |
| Islamweb, fatwa 228949 (S23) | Supplementary, not a Palestinian body | Estimating past years when records are incomplete (§6c) |
| Dar al-Ifta / Higher Fatwa Council, Decision 193/1 (S24) and Fatwa 803 (S25) | Official Palestinian publications, cited from the team's references (no online copy linked) | Livestock: trade herds by value, grazing herds sent to review (§6b) |

The Ministry of Awqaf runs the Zakat fund and services (S01, S02); no
published Ministry algorithm was found, so none is claimed.

**The 2026 announcement (S03).** The Higher Fatwa Council decided on
12 Feb 2026; Dar al-Ifta published it on **23 Feb 2026** with Zakat al-Fitr
and fidya for Ramadan 1447. It adopted **7,000 JOD** (85 g × ≈83 JOD/g) and
allows adjustment as gold prices change. Publication date and applicability
are separate facts, and one announcement is not a figure for every date in
2026. Using it only for its season (23 Feb – 19 Mar 2026) made the Nisab
flat at 7,000 JOD through Ramadan and jump back to the gold estimate (about
9,700–10,200 JOD then) on either side, so Sure does not use it as the
Nisab: **the Nisab is estimated from the day's gold price on every date,
Ramadan included**. For a report date in that season the Nisab card and
*See inputs and sources* show the announcement for reference, with its
official link. The code still supports an official figure used as the
Nisab for its own season (`Publication#role` `:nisab`); the 1447 entry is
`:reference`. This is a product decision documented here, not a ruling.

---

## 3. What comes from Sure and what the user provides

| From Sure (read, never asked) | From the user (asked once, where it matters) |
|---|---|
| Which accounts are eligible: the user's own manual cash accounts (any kind: cash, checking, savings, deposits, or no subtype), in any currency, included in reports. One added later is offered with Add / Leave out and counts from its own dated balances once added | Which eligible accounts are in the report (all are preselected on the first report; that is not a declaration) |
| Each account's trusted balance on the date (§8), with the date it comes from | Their share of each account (a percentage or an amount in the assessment currency), and from when it applies |
| Dated exchange rates and gold prices (§4) | Whether unseparated bank interest is in their share: no, or yes with the amount |
| Each property's and vehicle's latest valuation on or before the date | Why they hold it (personal, rented out, used for work, held for sale) and, if held for sale, their share |
| Credit-card bills due and unpaid on the date (§7) | Whether a suggested debt is kept, left out or corrected; what was due on a loan; other debts due |
| The Hawl: its start from the dated records, the Hijri anniversary, dips and total depletion (§6) | A local Hijri correction or a corrected completion date, if the local calendar differs |
| | That all their cash on the date is in the listed accounts; that the listed debts are all of them |

Nothing calculated is stored. There is no parallel ledger and no
"rebuild everything" button.

---

## 4. Currencies, quotes and valuation

**Calculation currency.** New assessments use the family's primary currency
when Sure recognizes it as a national currency with at most three decimal
places. Otherwise the assessment starts in JOD. Existing assessments keep
their saved currency. Where the supported family preference differs, the
report and Past Years can show a secondary equivalent of the obligation
using the report date or anniversary.

**Direction.** Each quote gives the value of one unit of the source currency
in its target currency. An identical pair uses 1. Sure applies the dated
share and adjustments in the source currency, converts and sums with
`BigDecimal`, then compares the unrounded totals before rounding the final
obligation.

**Sources** (`ZakatAssessment::RateSource`), in order:

1. Sure's Frankfurter provider narrowed to the **Palestine Monetary
   Authority** dataset (`frankfurter:PMA`, middle rates,
   [pma.ps](https://www.pma.ps/currency-exchange-rates)). Each answer carries
   the date PMA published it. PMA also publishes gold (XAU, one troy ounce of
   fine gold) in JOD. This adds an optional `dataset:` argument to
   `Provider::Frankfurter`; existing callers are unchanged.
2. Sure's configured exchange-rate provider when PMA does not quote a pair
   (Frankfurter's blended central-bank rate in a default setup).

Wise was considered as an example: its API needs credentials and entitlement
that this setup does not have, so it is not used and not claimed.

**Which quote is used** (`ZakatAssessment::Rates`):

The selected date, Hawl timeline, and past-year anniversaries use the same
resolver. For recorded holdings and debts it first uses an applicable manual rate for that pair, then a usable
provider answer requested for that date. If neither is available, it uses
the most recent dated cache entry within the window. When published cache
entries share a date, single-date entries take priority, followed by the
configured provider order.

| Quote | Used? | Result |
|---|---|---|
| A rate entered with a source, on the date given or in the following 5 days | yes | **estimate** |
| A provider answer published on the requested date | yes | exact |
| Report date is today; latest published quote ≤ 5 days old | yes | definitive (the publisher lags a day or two) |
| Past date with no quote of its own; latest earlier quote ≤ 5 days old (a weekend, a holiday) | yes | **estimate**, with the quote's date shown |
| A historical series entry within the window | yes | **estimate**, with its date and provider shown |
| Older than 5 days | no | review: "rate too old" |
| Dated after the report date, zero, negative, non-finite | no | never stored as usable |
| No source quotes the pair | no | review, with **Enter a rate** for an eligible holding or debt pair |
| First fetch pending | no | **Getting rates** until the job has an answer |
| Fetch failed and no usable quote remains | no | unavailable until a later check succeeds |

The 5-day window is the one Sure's own conversions use for a recent rate
(`ExchangeRate.find_or_fetch_rate`).

If the first source's answer is too old for the date (a publisher pausing
over a holiday), the next source is asked, and a recent quote from a later
source is preferred over a stale one from an earlier source.

**Fetching.** The report and Past Years read `zakat_rate_quotes` while
rendering and use the same scheduling check. Either page can request a
missing historical series. A visit to Past Years also checks for quotes on
the completed anniversaries. `ZakatRatesJob` fetches only work that is due,
with up to 12 single dates per run. Each cached quote keeps its provider,
quote date and retrieval time. A failed refresh keeps the usable quote or
series coverage already saved. The job refreshes open pages through Sure's
family stream when the selected rate, the history, or its availability
changes.

Transient failures postpone another attempt for five minutes. Unsupported,
invalid, and empty answers postpone it for a day. A later visit can retry
after that delay. A successful single-date quote from an earlier day follows
its own hourly freshness check until a later publication can no longer
appear. Recent historical windows can be checked again after 12 hours.
Dates beyond existing coverage stay unknown until the series arrives. Only
currency codes and dates leave the app.

**Provider status, checked live on 4 Dec 2026** (development stack): PMA
answered USD→JOD 0.709, ILS→JOD 0.21775 and XAU→JOD 2,562.06 per troy ounce,
all published 2 Dec 2026 (the latest on that date), and full daily series
from Nov 2025 (259 publications, none on Fridays and Saturdays). For a past
date, 30 Nov 2026, it answered 0.709, 0.21477 and 2,591.47, published that
day. Automated tests never call the network: they store deterministic quotes
in the cache, and provider behaviour (success, future date, zero, 422
unsupported, 404, network error) is tested with a stubbed provider.

---

## 5. Nisab (R01)

`ZakatAssessment::Nisab` resolves the threshold for the report date:

1. **Published.** An entry in `Nisab::PUBLICATIONS` whose own context covers
   the date: its original amount, currency, authority and link. If the denomination differs from the assessment currency, Sure uses a dated provider quote to convert it. The S03 announcement is a reference.
2. **Estimated from gold.** `85 g × (PMA's XAU→JOD price ÷ 31.1034768 g per
   troy ounce)`, at the dated quote rules of §4. Shown as **Estimated from
   85 g of 24k gold**, with the quote date and publisher under Calculation
   details. If the calculation currency differs from JOD, Sure uses a separate dated provider quote and shows its provenance alongside the gold quote. XAU is fine gold and is taken as 24-karat. The result stays
   **Estimated Zakat** even when everything else is confirmed.
Both Nisab paths use provider evidence independently of manual rates or a user-entered metal holding price. When a required quote is missing, Nisab and the affected obligation remain unavailable while the report shows the verified partial figures.

---

## 6. Hijri calendar and the Hawl (R02, R15)

**Convention.** Hijri dates use the **tabular Islamic calendar, civil epoch**
(the `islamic-civil` calendar of ICU/CLDR): years of 354 or 355 days, leap
years 2, 5, 7, 10, 13, 16, 18, 21, 24, 26 and 29 of each 30-year cycle. The
server converts both ways (`ZakatAssessment::Hijri`); the Ruby
implementation was checked against the browser's ICU `islamic-civil` for
every day from 1990 to 2060 (25,568 days, identical). Rails stores one
canonical `Date`; Hijri dates are only derived from it or typed and
converted into it.

**Local sighting.** Palestinian months follow moon sighting, which can differ
from the tabular calendar by a day or two. A report carries a correction of
−2…+2 days that shifts every Hijri date it shows and how a Hijri date the
user types is read. The completion date itself can also be corrected; the
report then shows the calculated date beside it.

**Anniversary.** The Hawl completes on the **same Hijri month and day one
Hijri year later**; if that day does not exist (the 30th of a month that has
29 days that year) it is that month's last day. Never 365 or a fixed 354
days.

**Display.** Gregorian first, Hijri in parentheses, on the report date, the
Hawl marks and the date confirmations. Dates are accepted from 1900 to 2100
(1317–1528 AH), so a mistyped year is refused instead of breaking the page.

**Start, from the records.** Sure takes the Hawl from the dates it records
money entering the user's accounts. An opening balance counts from its own
date, and every entry from the date it carries, not the day it was typed: a
deposit recorded today for 10 November is in the balances from 10 November
(and a report for 9 November does not include it). Before an account's first
recorded balance it held nothing.

For every day from the first record (up to five years back) Sure works out
the user's share of their cash and of anything held for sale, in the assessment currency at that
day's rate, and compares it with that day's Nisab (the published figure in its
own season, else that day's gold price). The Hawl starts on the **first day it
reached Nisab after the last day it was all gone**. If that is the first day
Sure has a record for, the report says so ("First balance recorded in Sure").

- A dip below Nisab with some money left keeps the Hawl (R15).
- A day with nothing left at all restarts it: the next Hawl starts when the
  money reaches Nisab again (S20).
- If a day cannot be valued because a balance, account detail, or dated rate
  is unverified, it cannot establish depletion. This includes days between
  the legs of a confirmed transfer. A later verified zero can establish a
  new cycle. Past years whose continuity depends on the gap need review
  before Sure calculates an amount.
  Previously verified year dates and dates with recorded payments can still
  be opened during a gap. Sure shows the saved payments and recalculates the
  year from the records when verification becomes possible.
- Debts due on earlier days are not deducted when finding the start (see
  §12).

An entered currency rate can establish that wealth reaches Nisab on a day
when the rate is valid. Sure flags the Hawl timing as estimated when the
search for the start used an entered rate between the last verified zero
and the threshold crossing. Each day is valued using its own date. An
older entered rate can therefore support an earlier Hawl date while later
valuations use their own applicable rates.

The day-by-day rates and gold prices are fetched once per window by the job
(recorded in the database so the web and worker processes agree; a window
ending in the last few days is fetched again after 12 hours) and stored under
their own `<source>:series` key, apart from single-date answers, so a series
can never relabel an estimated weekend quote as exact.

**Years.** The report, chart and Past Years use the same sequence of
anniversaries, calculated from the day wealth first reached Nisab in that
chain. Before the first completion the result is **Hawl in progress**. On an
anniversary the amount can be due. After a completion, the report shows an
estimate for the later date and **View that date** opens the completed year
in Past Years. **Back to Zakat** returns to the saved report with its date
and confirmations intact. A different report date is saved through **Change
date** in the report header. If a correction delays a completion, the report
shows that year as in progress from its originally calculated date until the
corrected day.

**Corrections.** **Review Hawl dates** in the report result opens the local
Hijri setting and the optional completion-date correction. Each annual cycle
has its own correction, keyed
to its original Nisab crossing and its position in that chain. If later
records establish a different crossing, the new chain uses its own dates.
A corrected completion ends its year and starts the following year, whose
calculated anniversary remains anchored to the original crossing. **Review
past years** first lists a year on its effective completion date.

Sure calculates the nth anniversary directly from the Hijri month and day
of the original Nisab crossing. This keeps a local sighting correction
specific to the year it corrects. It also preserves the original day when a
later month is long enough to include it again. For example, an anniversary
on the 30th falls on the 29th in a shorter month. Using that shortened date
as the next anchor would move later anniversaries to the 29th as well.

Saving or removing a correction moves the year's payments, remembered dates
and any manual estimate in the same transaction. If a destination date is
already associated with another year, a payment or an estimate, the correction
is declined so the records stay with their years. Payments beyond an earlier
report date are shown under *Payments for a year not listed now*.
Sure records payments when users confirm them.

**Bank interest and the Hawl.** The day-by-day series counts only the
owner's eligible cash: their share less the bank interest entered for the
account (S21), as the report does. Example: an opening balance of 8,000 JOD
that includes 2,000 JOD of interest is 6,000 JOD of eligible cash, below a
7,000 JOD Nisab, so the Hawl starts only on the day a later deposit takes
eligible cash to 7,000 JOD or more. Sure knows the interest amount as of the
report date, not when it was received, so it is taken out of every day; if
it arrived later, the Hawl may have started earlier. The result says so
under *Why it's an estimate*, and each past year notes it.

---

## 6a. Assets (R04–R07)

The **Assets** section lists the user's own properties, vehicles and other
assets in Sure (any currency; share grants never bring another member's in).
**Add asset** opens a picker in the report: Home or apartment, Land,
Vehicle, Trade inventory, Gold, Silver, Sheep or goats, Cattle, Camels or
Other. Each asks only what its kind needs and becomes an account in Sure (a
property, vehicle or "other asset", so net worth sees it) with its Zakat
answers (`ZakatAssessment::NewAsset`). **Add cash held elsewhere** opens the
same account picker as Sure's main page, in its modal, and returns to the
report, where the new account waits under *New accounts* to be added. For
each asset the user says why they hold it, from a date if it changed; the
form shows only that kind's purposes, each with its ruling:

| Purpose | Kinds | Counted? |
|---|---|---|
| Personal use | home, land for one's own home, vehicle, other | No: "no Zakat in a home lived in, whatever its value" (Fatawa vol. 6, p. 66); house, furniture and vehicle are basic needs (p. 67) |
| Rented out | home, land, vehicle | No: the asset itself is excluded; rent received is counted with the cash once it completes a Hawl (p. 67) |
| Used for work | home or other building (a shop, office or workshop), land, vehicle, other, working animals | No: premises, production machines and equipment are not zakatable; the stock a business sells is (p. 67). Property held for resale still counts under *Held for sale* |
| Held for sale / trade inventory | every kind | Yes: the user's share of its **latest valuation in Sure on or before the report date**, in the assessment currency at that date's rate (pp. 66–67, S08) |
| Kept as savings | land, gold, silver, other | Yes, like goods for sale: land kept to save or invest (p. 66); gold saved for later or for a child joins the rest of one's money (p. 65) |
| Jewelry worn | gold, silver | No: customary jewelry, including mahr and wedding gifts, is not zakatable, the majority view Dar al-Ifta prefers (p. 65). Jewelry marked as beyond custom shows **Needs review** |
| Grazing herd | sheep or goats, cattle, camels | **Needs review**, no amount (see §6b) |

**Prices are the user's own.** For a home, land, vehicle, trade inventory,
herd or anything else, the form asks for **Your estimated price** on a date
("Sure never estimates the price for you"). Sure has no price model and
fetches no property price: an asset held for sale or as savings counts only
at a valuation the user entered, and without one it asks for **Add a
valuation**. Gold is the one exception: with no price given, its value comes
from its weight at the day's published gold price.

Each row shows its contribution or why it isn't counted. Before an amount is
shown the report flags, next to the asset:

- **purpose not set** (or set only from a later date);
- **no valuation** in Sure on or before the date (never valued at zero; the
  fix opens Sure's own Add a valuation);
- for stock held for sale, **share not set**;
- **Hawl not confirmed** for stock that became held for sale after the Hawl
  year began (the figure stays an estimate).

Stock held for sale also counts toward reaching Nisab when the Hawl start is
taken from the records, from the day it is held for sale.

---

## 6b. Gold, silver and livestock (R04, R07)

**Gold and silver** take the weight without stones, the purity (gold by
karat: 24, 22, 21, 18, 14, 12 or 9; silver by fineness: 999 to 800), the
purpose, the owner's share and a dated price per gram:

- Pure grams = weight × purity (21k = 0.875; 120 g of 21k is 105 g pure).
- Saved or traded metal counts at **pure grams × share × price per gram**, converted to the assessment currency and joins the money compared with the **gold-based cash Nisab**
  (Fatawa vol. 6, p. 65: saved gold "is added to the rest of your money").
  Gold uses the day's published gold price (PMA via Frankfurter, as for the
  Nisab) unless the user gives a dated price; silver always needs one, as no
  silver price feed is used. A price the user gives makes the result an
  estimate.
- The metal thresholds are shown in the form: **85 g of pure gold** (20
  mithqal × 4.25 g) and **595 g of pure silver** (200 dirham × 2.975 g), and
  the money Nisab "is valued by gold or silver" (Israa 116, p. 55, S22). The
  cash Nisab stays gold-based (R01). When the user's silver alone reaches
  595 g pure while the total stays below the gold-based Nisab, the result is
  **Review needed**, naming each silver asset, never a green Below Nisab: the
  unsettled silver rule comes before the headline.
- **Dated holding and price.** Gold or silver counts from its first
  valuation in Sure (the *Value on* date it was added with): a report dated
  before that leaves it out (*Not held on this date*), never as review. A
  price per gram the user entered counts only on or after its own date, so a
  November price is never used for October; for an earlier date gold takes
  that day's published gold price, and silver, which has no price feed,
  needs a price valid on that date (**Review needed**, naming the asset).
  The report, the day-by-day chart and past years value it the same way and
  show the price date.
- Customary jewelry is not counted (p. 65). Jewelry the user marks as beyond
  what is customary adds nothing and makes the result **Review needed**,
  naming that piece; the Fatwa Bank item 189 (S15) discusses excessive
  jewelry, but no Palestinian threshold for it is cited, so the app does not
  decide it.

**Livestock (S24, S25).** The Palestinian Dar al-Ifta publishes Higher Fatwa
Council **Decision 193/1** and **Fatwa 803** on the Zakat of livestock. Both
are cited here as references supplied by the team; no online copy is linked,
and this build does not reproduce their schedules. This release:

- counts a herd **held for sale** once, as goods for sale at its market
  value (never also as livestock);
- sends a **grazing** herd to review: it adds nothing and makes the result
  **Review needed**, naming the herd, with its count and value recorded for a
  scholar. A past year in which a grazing herd was held is **Needs review**
  too;
- does not count fed animals kept for the household or working animals as a
  grazing herd; their hint says to review with a scholar if unsure.

Automated head-count schedules (the Nisab and what is due for each species
and age class) come later, once the applicable tables and their edge cases
have their own tests.

---

## 6c. Past Hawl years (R16)

**Review past years** (beside *Your wealth against Nisab, day by day*, or in that section's empty state when there is no chart) lists every Hijri Hawl year
completed on or before the report date, newest first, in every chain the
records show: a year completed before a later total depletion is kept. Zakat stays due for each year that met the conditions, even if
it was not paid then; ignorance removes the sin, not the obligation, and
Zakat does not lapse with time (Dar al-Ifta fatwa 889, S06).

When the report has no readable accounts, its empty card also offers the same
**Review past years** link if that user's assessment has remembered Hawl dates,
saved payments or manual estimates. A first visit without saved history keeps
the single **Add account** action. The history check runs inside the existing
report snapshot and only for the empty report.

Each year is read from the same day-by-day records as the Hawl and the chart
(`Evaluation#past_years`), so a backdated change recalculates it on the next
view. Each shows:

- its start and end in both calendars;
- what was held at its end (each account and counted asset, in its own
  currency and in the assessment currency at that day's rate; gold and silver by pure grams at
  that day's price, as in the report and the chart);
- the debts as Sure reads them on the anniversary itself, converted at that
  day's rate, so a bill due and unpaid then stays in that year after it is
  paid;
- that day's Nisab (published or estimated from gold, with the gold price per
  gram) and the rates used, with the same source and quote date shown in
  the selected-date report;
- the calculation (wealth − debts = base; Zakat at 2.5% when the base is at
  least the Nisab);
- its **calculation status**, and separately its **payment status**.

**Calculation status** is one of:

| Status | When |
|---|---|
| **Due** | Every fact is known and the base is at least a published Nisab |
| **Estimated** | The amount can be worked out using an estimated Nisab or quote, an entered rate in the Hawl timeline, or an estimated opening or interest history |
| **Below Nisab** | Every fact is known and the base is below that day's Nisab |
| **Needs review** | A fact is missing (no Nisab for that day, a day the records can't value, a missing rate, a debt to review) or a category rule is unsettled (silver at its own Nisab, a grazing herd, jewelry beyond custom). No amount is worked out, and **never** Nothing due |

A year that needs review offers **Add your estimate for this year**: the
user's documented estimate supplies the amount while the records are
incomplete. As soon as the records produce an amount, including zero below
Nisab, Sure uses it in the year list, calculation detail, and payment balance.
The saved estimate and its basis remain visible for reference.

**Payments** the user confirms are recorded per year (`ZakatPayment`: amount
in the assessment currency, date, note) and kept apart from the calculation: Paid, Partly paid
(with what remains) or Unpaid, shown only when an amount is known to be due.
The page states its inclusive payment cutoff: **today**, independently of the
saved report date and the selected anniversary. Payments after those dates
still settle that year's obligation. The year picker, detail, manual estimates
and unmatched-payment list all use the same cutoff and snapshot. Later-dated
rows are retained and become visible when that cutoff reaches their date.

**Years before the records.** Where the records in Sure don't reach back,
the user can add an **estimate** for a Hawl year (`ZakatPastYear`): its end
date, what was held, debts due, the Nisab that day if known, and what
supports the estimate. This follows Islamweb fatwa 228949 (S23, supplementary
guidance, not a Palestinian body): when unsure, investigate when Nisab was
reached and how much was held, and pay what gives a strong presumption of
discharge. Estimates are always labelled **Estimate**, show their basis, and
a year without a Nisab figure stays **Needs review**.

**One year at a time.** The page is one card: a list of every year (from
the records and the user's estimates, newest first) and the chosen year
beside it, so years are never stacked under each other. Each entry in the
list shows its calculation status, its payment status, what was due and
what was paid, with a bar for the share paid; a year with no amount says
*Not worked out*, a year below Nisab *No Zakat due*. Choosing one replaces
only that card (a Turbo frame) and updates the address (`?year=`, the
year's last day), so a year can be linked to and the back button works. On
a wide screen the list sits on the left; on a phone it is a row to swipe,
which keeps the chosen year in view. Recording or removing a payment, or
saving an estimate, comes back to the same year.

The chosen year shows **Your wealth against Nisab that year**: the same
day-by-day chart as the report (same controller, legend, readout and table),
from two weeks before the year to its anniversary, with *Hawl began* and
*Year completed* marked. Both charts show **wealth before debts**, the evidence
used to establish the Hawl. They do not project the saved report's debts or
debt exchange rates backward. Each anniversary's calculation separately
deducts debts due and unpaid on that date at that date's rates. A bill paid
later still reduces the earlier anniversary's eligible base; its payment
does not change the chart's pre-debt meaning. Then come the figures and payments, with a bar for
the share paid. **Add an earlier year (estimate)** is a collapsed form under
the card; it opens by itself when a partial year asks for an estimate.

---

## 6d. How the Nisab and the Hawl are shown

Three visuals sit under the result. Every figure in them is also written
out (or in a table), so none is only readable from a chart.

**Nisab card.** The status (Above, At or Below Nisab, or Comparison
unavailable) at the top. Then a segmented ring labelled **Wealth
breakdown**: each segment is a category's share of what counted before
debts (cash, gold and silver, assets held for sale; a category with nothing
in it is left out), and its centre gives eligible wealth after debts as a
share of the Nisab, cut to a whole percent (*201% of Nisab* in the demo).
Beside the ring on a wide card, above it on a phone, each category with its
colour and amount in the assessment currency, then **Debts deducted**, **Eligible wealth**,
**Nisab threshold** and **Above (or Short of) Nisab by**. One line gives
the threshold's source and date (*Gold-based estimate · 29 Nov 2026 · 85 g
× 83.282 JOD per gram*, or the published figure). When the comparison isn't
available the percentage is blank and the card says what's missing, with
its fix. Every value in the ring is also written out, and the ring has a
text alternative. Blue (cash), pink (assets held for sale) and amber (gold
and silver, a shade darker in dark mode) were checked for colour-blind
separation and contrast in both themes. There is no way to change the
Nisab from the card.

**Hawl card.** How far the report date is through the Hijri year (Day N of
354 or 355), a progress bar, a status badge (In progress, Completes today,
Complete), and the start, report and completion dates in both calendars with
where each came from.

**Your wealth against Nisab, day by day.** A line chart drawn from the same
day-by-day series the Hawl is read from (`Evaluation#hawl_series`): the
user's share of cash and goods for sale in the assessment currency at each day's rates (blue)
against that day's Nisab, drawn as a smooth line (each day's 7-day average;
the readout and table keep the exact figure), on one axis in the assessment currency.

- On days with money below Nisab the shortfall between the two lines is
  shaded; a note says that a dip does not restart the Hawl, only reaching
  zero does.
- The Hawl's start (*Reached Nisab*, or *Hawl year starts* at an
  anniversary), the report date and the completion are marked at their true
  dates, each label with its date (*Report date · 29 Nov 2026*). The report
  date is a solid line, the completion a lighter dashed one, the start a
  thin line, so they read apart without colour. The labels sit over their
  lines in one row when they all fit; otherwise (close dates, a phone) they
  move together to a compact key above the chart, each with a sample of its
  line. When the Hawl completes on the report date there is one marker,
  *Report date · Hawl completes*.
- The Hijri months run under the Gregorian axis; the months of the Hawl year
  are filled. Their short names show when they fit, full names on hover.
- It covers a month before the Hawl year up to the later of its end and the
  report date (the last year read when the Hawl is unknown).
- Pointer, touch or keyboard (focus the chart; arrows move a day, Shift a
  week, Page Up/Down 30 days, Home/End) show a readout: the date in both
  calendars, both figures, the gap and the day of the Hawl.
- **Show the figures as a table** lists the month ends, the Hawl start and
  the report date with both figures.

Blue and pink were checked to stay distinct for the common colour-vision
deficiencies and against both light and dark surfaces; the warning yellow is
kept for the shortfall only. Amounts in the axis, readout and table follow
Sure's privacy mode. The cards sit side by side only when the report column
is wide enough (container queries), so they also read well beside Sure's
chat panel and on a phone.

---

## 7. Debts due on the date (R03)

`ZakatAssessment::DebtReader` reads only liability accounts the user owns in
Sure (a share grant never brings another member's debt in).


A debt the user adds has a **date of the debt**. It is deducted in the
report and anniversary calculations for that date and every later one
(never before). The charts and Hawl start use wealth before debts.
Editing the debt recalculates affected historical assessments. Removing it
removes that deduction from all affected dates, including past anniversaries,
and can increase the recorded calculation of Zakat due. The edit drawer and
removal confirmation explain this before removal. Removal does not record
repayment or a settlement date. Saved Zakat payments, manual estimates and
their bases, and account entries and balances are not changed. This release
does not add a manual-debt repayment history or infer one from removal.
For both the report and past anniversaries, an unresolved debt or missing
debt conversion leaves the debt total and eligible base unavailable. Known
individual deductions stay visible, and no Zakat amount is asserted from a
partial debt total.

| Liability | What Sure suggests |
|---|---|
| Credit card with statement and due days | Sure's own statement summary **as of the report date**: the closed bill less payments made after it, up to the date. Due on or before the date and not fully paid → that remaining amount, with the bill's due date. Paid, nothing owed, or not due yet → nothing (listed quietly). If the newer bill is not due yet, an older bill carried inside it that was still unpaid when it fell due is suggested on its own. |
| Card without a statement cycle, or one Sure cannot read for the date | Review: "Enter any amount that was due and unpaid" |
| Loan, line of credit, other liability with a balance | Review: Sure records what is owed, not what had fallen due. The user enters the installment due and unpaid on the date, or confirms nothing was. A loan's whole balance is never deducted. |

The user can **leave out** or **correct** a suggestion for that bill (a
correction counts as their figure, labelled "Corrected by you"), and **add
other debt due** for creditors Sure does not track, in any currency, due on
or before the date, at their share. A payment already made before the date
is already in the cash and in the card's remaining amount, so it is not
deducted twice; the form asks not to re-enter a debt listed from Sure.

**"Are these all your debts due on this date?"** must be confirmed for the
report date; empty debt data never means "no debt". The confirmation records
a fingerprint of the debts it covered: a new, removed or changed line asks
for it again, and nothing else. The button sends the fingerprint of what the
page showed, so a debt that appears between showing and clicking (a sync,
another tab) is never confirmed unseen; the same holds for the coverage
confirmation and the included accounts.

For an older bill inside a newer one, payments are counted from the day
after the earlier close up to the report date, including a payment made on
the newer statement's close day.

---

## 8. Reading balances you can trust (§15)

`ZakatAssessment::CashReader` reads Sure's own materialized
`Balance#end_cash_balance` rows, in each account's currency. It never
recomputes a balance or converts one. For each included account, on the date:

1. **Eligibility now.** Otherwise a generic "an account can no longer be
   used", with nothing about it shown.
2. **A trusted basis**: the latest opening anchor or reconciliation on or
   before the date, which the stored balance on its own day equals. Rows Sure
   generates before the first anchor never count; the fix links to Sure's own
   **Add a balance** flow for that account.
3. **No foreign-currency entries** from the basis on: Sure cannot show which
   dated rate such an entry was booked at, so the account needs review
   (converting a verified balance is separate from building it).
4. **A stored row** on or before the date, carried forward only if nothing
   happened after it.
5. **A non-negative balance.**
6. **No transfer gap** between two included accounts on the date. A transfer
   between them never creates cash or resets the Hawl.

Everything for one report is read in one `REPEATABLE READ` snapshot.

**Proving the balances are current** (unchanged from V1,
`Account::BalanceRevisions`): every balance-affecting write bumps
`accounts.balance_inputs_revision` in its own transaction (entry callbacks
and the CSV bulk insert); `Balance::Materializer` stores the revision it
covered under the account lock; `Account::Syncer` queues one more sync after
a completed run that missed a write. The report is ready only when every
included account **and every liability the debts are read from** is covered.
Otherwise it shows **Updating balances** while a sync is running, or
**Review needed** with Sure's own **Sync** action when it failed or nothing
is coming. Multi-currency conversion never makes a stale balance look ready.

---

## 9. The calculation and result states (§11–§12)

```
cash  = Σ over included accounts: (balance × share − unseparated interest) × rate to the assessment currency
trade = Σ over assets held for sale: dated valuation × share × rate to the assessment currency
debt  = Σ over debts that count: amount × share × rate to the assessment currency
base  = max(cash + trade − debt, 0)
Zakat = 2.5% × base, rounded once, half up, to the calculation currency's precision
```

The comparison with Nisab uses the unrounded base: **Above Nisab** when
greater, **At Nisab** when equal (equality meets it), **Below Nisab**, or
**Comparison unavailable**. Against an estimated Nisab it says so.

**Calculation for this report date** sits inside the result card. Its
existing arithmetic uses a short design-system table: each counted category, eligible debts
deducted, **Eligible wealth** and the Zakat at 2.5% (or why there is none:
below Nisab, not due before the Hawl completes, or not worked out yet). The
report date sits beside it. A separate Hawl date is labelled with an
explanation of why the figures can differ. For a completed year, the result's
primary action opens its calculation in Past Years. Missing-input checks appear once beside the
result, with the first actionable check emphasized. Each account,
asset and debt in or out, the dated rates, how the Nisab was set, the Hijri
convention, the rules and their sources are behind **See inputs and
sources**.

The result card gives short reasons for uncertainty and a scope note. Its
one primary action follows the assessment state: fix the first actionable
check, inspect accounts while updating or below Nisab, review the Hawl while
in progress, or open the completed year. **View that date** still opens the
effective completion date when it precedes the report date. Full estimate
explanations remain under **Inputs and methodology → See
inputs and sources**. Every cash account, asset and debt is explained there in
plain sentences: "You own 40% of this.", "Included because you hold it for
resale.", "Excluded because you use it personally.", the balance or
valuation and its date in the item's own currency, the rate with its source
and date, and the contribution in the assessment currency. An item with something missing says
**Not known yet** next to its fix (Set share, Add a valuation, Review
debt…), never zero.

Zakat drawer saves deliver their notice in the Turbo response itself, before
visiting the report. The existing notification tray contains a Zakat-only
permanent status slot, so a competing GET cannot consume the feedback and a
refresh morph cannot erase it before the existing toast dismisses. The slot
is present for all Zakat controllers, including directly opened date forms,
and does not preserve the rest of the page or its financial figures. Plain
HTML submissions retain the existing Rails redirect and flash behavior.

| State | When (first match wins) |
|---|---|
| **Updating balances** | a balance sync is under way |
| **Getting rates** | the report or Hawl is waiting for a first rate or gold price fetch |
| **Review needed** | anything missing, unknown or behind; each reason is its own tinted row with its fix button on the right (under the message on a narrow screen), and the verified part is a quiet "Verified so far" footer under the list |
| **Below Nisab** | base below the Nisab (qualified if the Nisab is estimated) |
| **Hawl in progress** | the report date is before the Hawl completes |
| **Estimated Zakat** | the Nisab is estimated, a rate is from an earlier day or entered by the user, or the Hawl is unknown, unconfirmed or already past |
| **Zakat due** | otherwise: a published Nisab used for the date, Hawl completes on the date, every input confirmed (with the Nisab now always from gold, results are Estimated until an official figure is set up to be used) |

Arithmetic fixture (tests only, with a test-only published 7,000 JOD):
`6,000 JOD + 40% × 4,000 USD × 0.709 = 7,134.400 JOD`; minus a 100.000 JOD
debt due = **7,034.400 JOD**, **Above Nisab**, **175.860 JOD**. Variants:
cash of 7,100 − 100 = 7,000 is **At Nisab** (175.000 JOD); no share set on the
USD account is **Review needed** with 6,000.000 JOD verified so far.

---

## 10. Privacy, permissions and migration

- `/reports/zakat` always means `Current.user.zakat_assessment`. Every
  account, debt and rate id in the sub-routes is checked against what the
  signed-in user may read on each request; anything else is a 404, with no
  data and no write. Previews render only the user's own figures.
- Eligibility: the user's finance accounts, included in reports, historical,
  manual, **owned by the user**, any cash (Depository) account, any currency.
  A share, even `full_control`, is not ownership.
- The report can be turned off in Settings → Preferences (**Zakat report**,
  on by default, kept in the user's preferences). Off, the Reports link is
  hidden and every Zakat page redirects to Reports without reading or
  starting a report; the answers are kept.
- Rate queries carry only currency codes and dates.
- Choices, debts and reports are deleted with the user (cascades); amounts
  use Sure's `privacy-sensitive` class.

Zakat uses Sure's existing privacy toggle and persisted preference. Exact
financial figures, including Nisab and rate figures, payment totals and remaining
amounts, recorded payments, estimate figures and supporting notes, share previews
and chart/table readouts follow the same blur behavior. Financial form inputs use
the existing `privacy-sensitive-interactive` class so they remain editable with
the pointer or keyboard. Labels, dates, year links and save/remove controls remain
usable. Revealing amounts restores their existing precision immediately; privacy
mode changes presentation rather than calculations or stored financial data.

**Migration `20261205090000`** adds `zakat_account_choices`,
`zakat_debt_items`, `zakat_rate_quotes` and the new report columns, and marks
existing reports `inputs_version = 1`. On their next read,
`ZakatAssessment::LegacyUpgrade`:

- keeps the selected accounts included and the other eligible ones left out;
- carries answers over **only if they had been confirmed for the saved date
  and accounts**: "confirmed" ownership becomes All mine on each account,
  interest answers apply per account, "complete"
  coverage becomes a coverage confirmation;
- does **not** carry over a threshold the user typed: it stays untouched in
  the legacy columns, and the Nisab comes from the publication or gold (§5);
- turns a confirmed debt into a debt **in its original currency**, due on the
  saved date; the debts confirmation carries over only if Sure has no
  liability of its own to suggest for that date;
- keeps a V1 Hawl start and due date confirmed for the saved scope as a
  completion-date correction (it applies only while the records put the
  Hawl start on the same day); unconfirmed V1 dates and the depletion
  answer are not carried, since the Hawl now comes from the records;
- leaves the legacy columns untouched and sets the method to `PS-CASH-V2`.

---

## 11. Architecture

| Piece | Files |
|---|---|
| Report, choices, debts, quotes | `app/models/zakat_assessment.rb`, `zakat_account_choice.rb`, `zakat_debt_item.rb`, `zakat_rate_quote.rb`; migrations `20261204120000`, `20261205090000`, `20261205140000` (purpose), `20261205160000` (drops the user's own Nisab threshold), `20261205170000` (asset kinds, metals, herds), `20261205180000` (past-year payments and estimates); `zakat_payment.rb`, `zakat_past_year.rb`, `zakat_assessment/new_asset.rb` |
| Calculation | `app/models/zakat_assessment/policy.rb` (pure), `evaluation.rb` (one snapshot, one path) |
| Readers | `cash_reader.rb`, `debt_reader.rb`, `rates.rb`, `rate_source.rb`, `nisab.rb`, `hijri.rb`, `date_input.rb`, `legacy_upgrade.rb` |
| Hawl and saved history | `hawl_cycle.rb`, `past_year_review.rb`; migrations `20261212120000` (remembered year boundaries), `20261212130000` (cycle corrections) |
| Rates job | `app/jobs/zakat_rates_job.rb`; `app/models/provider/frankfurter.rb` (`dataset:`) |
| Shared FX evidence and denominations | `app/models/exchange_rate/observation.rb`; migrations `20261214170000` (verified observation flag), `20261214190000` (saved denominations and legacy FX override targets) |
| Freshness | `app/models/account/balance_revisions.rb`, `entry.rb`, `balance/materializer.rb`, `account/syncer.rb`, `transaction_import.rb` |
| UI | `app/controllers/zakat_reports_controller.rb`, `app/controllers/zakat_reports/*` (accounts, assets, debts, debt decisions, rates, Hawl, date, date preview, past years, payments, past-year estimates), `app/controllers/concerns/zakat_share_input.rb`, `app/views/zakat_reports/**`, `app/helpers/zakat_reports_helper.rb`, `app/javascript/controllers/zakat_{form,date,preview,share,hawl_chart}_controller.js` |
| Copy (English only) | `config/locales/views/zakat_reports/en.yml`, `config/locales/models/zakat_assessment/en.yml` |
| Demo data | `app/models/demo/zakat_generator.rb`, `lib/tasks/zakat_demo.rake` |

Each calculation starts a PostgreSQL Repeatable Read snapshot and loads the
assessment afresh inside it. Balance revisions, dated holdings and debts,
valuation and ownership inputs, and cached rates are read there. Past Years
also reads its payments and estimates in that snapshot. The current report
scans the Hawl timeline and leaves anniversary calculations to Past Years and
the rate job. Share drawers take a smaller snapshot for the chosen account,
its balance or valuation, and its rate.

Remembered Hawl dates are saved after the read with a conditional update. A
concurrent correction or date reconciliation takes precedence over that write.
The rate worker closes its first snapshot before asking providers and uses a
new snapshot after the rate data is stored.

Sure's standard reporting reads its existing FX projection. Zakat reads the
shared provider observation before dates are filled or inverse rates are
generated. Zakat keeps its own freshness, source and retry rules. The saved
calculation currency controls Nisab, Hawl, obligations and settlement. A
preferred-currency equivalent is a dated display conversion.

The screens use Sure's Reports shell and design system (`DS::Card`,
`DS::Dialog` drawers, `DS::Disclosure`, `DS::Link`, `DS::Button`,
`DS::Alert`), tokens, icons, dark mode, Turbo and Stimulus. English amounts
always carry ISO codes with the currency's own decimals (`8,000.000 JOD`,
`100.00 USD`), never a symbol.

---

## 12. Assumptions and known limits

- The user's answers about ownership, coverage, debts and the Hawl are taken
  as given for what they cover.
- **Hawl start before debts**: the start taken from the records compares
  cash and stock with that day's Nisab without deducting debts that were due
  on that day.
- **Earlier unpaid card bills** are split out only one cycle back; older
  ones need the review path.
- **Loans**: Sure does not reconcile schedule rows against payments, so a
  loan is always a review item, never an automatic deduction.
- **Foreign-currency entries inside an account** stop that account (Sure
  cannot show their booking rate).
- **Linked or provider accounts**, investments, crypto, receivables and
  unpaid salaries are not read; owned accounts of those kinds are listed as
  "not covered by this method".
- **Livestock**: head-count schedules are not applied yet; grazing herds
  are Review needed only (§6b, S24, S25).
- **Charts show wealth before debts**, as used for the Hawl. Report and
  anniversary eligible bases deduct their own dated debts (§6c); the chart
  is not a daily reconstruction of unpaid debt or of Zakat due.
- **English only**: the Zakat pages are always English. JOD is shown across
  Sure with the Latin symbol **JD** (`config/currencies.yml`) instead of the
  Arabic-script symbol; the Zakat screens always use the ISO code.
- **Restricted funds** are not asked separately: money that isn't the user's
  is excluded through their share.
- **Properties and vehicles**: only the latest valuation in Sure on or before
  the date is used; Sure does not estimate a market value itself.
- **Rates**: PMA publishes on working days, usually a day or two behind; a
  past weekend date is therefore an estimate. One provider dataset is used for
  the day-by-day series.
- **Ownership metadata**: Sure records an owner and share grants, not a
  percentage or its dates, so the share always comes from the user in the
  Account details drawer. No "Set Zakat details" link was added to Sure's
  own account forms.
- **Wise** is not used: its rates API needs credentials and entitlement this
  setup does not have.
- This is a calculation aid, not a fatwa.

---

## 13. Tests and checks actually run

See the [Task 12 validation](../improvement/PROGRESS.md#task-12--final-submission-validation)
for the final implementation's test results, populated upgrade and performance
comparison with `hackathon-baseline`. The [demo runbook](demo-runbook.md)
contains the original walkthrough and its verification.
