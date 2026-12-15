# Zakat live demo runbook

Everything here is synthetic: the family, people, accounts and amounts are
made up for the demo. Do not use a real person's data.

The centrepiece is a **backdated change**: the report starts already
answered, two rows are explained, and then a withdrawal dated weeks ago is
added. The page shows **Updating balances** and comes back recalculated, and
the completed Hawl year in **Review past years** recalculates with it.

## Before the demo

```sh
# inside the devcontainer (docker compose project sure_devcontainer), with bin/dev running
bin/rails db:migrate
bin/rails runner 'User.find_by!(email: "zakat@example.com").zakat_assessment&.destroy!'  # start from a fresh report
WITH_REPORT=1 bin/rails demo_data:zakat   # idempotent; WITH_REPORT=1 answers the report's questions
bin/rails demo_data:zakat_history         # optional: 2020-to-today household history for Sure's dashboards
```

`WITH_REPORT=1` creates the report dated **29 November 2026** with every
share and purpose answered and cash coverage confirmed; only the debts are
left to confirm on screen. It also records what the user told the report
about earlier years: the Zakat paid for the Old savings account's two Hawl
years (190 JOD in full, then 100 of 220 JOD), and two years before any
record as their own documented estimates (December 2022, below Nisab;
December 2021, with no Nisab figure). Accounts added by hand to `zakat@example.com`
since seeding (any other manual cash account or asset) are part of the
report too and will show as review rows: delete them, or leave them out on
the report, before presenting.

The seeded report calculates in JOD. The demo family's primary currency is
USD, so the report and selected year can also show a dated USD equivalent
when that rate is available. Recorded payments and estimates use JOD.

`demo_data:zakat_history` (idempotent, about 3,000 synthetic entries) adds
the partner's **Household checking**, **Household savings**, **Household
Mastercard**, **Investment portfolio** and a **Car loan** (2022 to 2026), in
USD, shared with Demo User with full control and included in their finances.
Net worth, cash flow, spending, budgets and recurring then have seven years to
show. It also values the home and car from 1 January 2020. The Zakat report
never reads the household accounts (sharing is not ownership) and counts
neither the home nor the car (personal use), so every Zakat figure below
stays as it is.

Sign in at <http://localhost:3000> as **`zakat@example.com` / `Password1!`**
(synthetic credentials from `Demo::ZakatGenerator`), then open
**Reports → Zakat** (`/reports/zakat`) once before presenting: the page
fetches rates and the day-by-day history in the background on first open (a
few seconds, then it refreshes by itself).

In a second tab, open **Current account** in Sure, ready for the backdated
change. If typing it live is risky, keep
[`demo/zakat-demo-withdrawal.csv`](demo/zakat-demo-withdrawal.csv) ready to
import instead.

What the generator creates (family "Zakat demo family", timezone Asia/Hebron):

| Account | Owner | Currency | History | Seeded answer |
|---|---|---|---|---|
| Current account (checking) | Demo User | JOD | 3,000 on 20 Nov 2025; +6,000 "Year-end bonus" 10 Dec 2025; −3,000 "Car repair" 10 May 2026 → 6,000 | 100% mine, no interest |
| Family savings (savings) | Demo User | USD | 4,000 since 20 Nov 2025 | 40% mine, no interest |
| Shekel wallet (checking) | Demo User | ILS | 1,000 since 20 Nov 2025 | 100% mine, no interest |
| Home (property) | Demo User | JOD | 85,000 since 20 Nov 2025 | Personal use |
| Land plot for sale (property) | Demo User | JOD | 12,000 on 20 Nov 2025, revalued 14,000 on 1 Oct 2026 | Held for sale, 50% mine |
| Family car (vehicle) | Demo User | JOD | 9,000 since 20 Nov 2025 | Personal use |
| Visa card (credit card, statement day 5, due day 25) | Demo User | JOD | 100 "Pharmacy" 20 Oct 2026 → billed 5 Nov, due 25 Nov, unpaid | Suggested as a debt |
| Partner savings (savings) | Demo Partner, **shared with Demo User, full control** | JOD | 5,000 | Never part of Demo User's report |
| Old savings account (savings) | Demo User | JOD | 6,500 on 15 Jan 2023; +1,100 15 Jun 2023; −190 "Zakat paid" 10 Jan 2024; +1,390 1 May 2024; −100 "Zakat paid (part)" 5 Jan 2025; −8,700 "Home renovation" 1 Sep 2025 → 0 | 100% mine; empty on the report date, so it adds nothing today |

## Five minutes

| Time | Do | Show / say |
|---|---|---|
| 0:00 | Reports → **Zakat** | The seeded report, 29 November 2026 in both calendars. **Review needed** has one row left: confirm the debts. The card bill is already suggested: *Visa card, from Sure, due 25 November 2026, −100.000 JOD*. Click the green **Yes, that's all**. |
| 0:20 | The result | **Estimated Zakat 356.194 JOD**, and under it what makes it an estimate: the Nisab is estimated from the gold price, and the Hawl completed on 10 November (**View that date**). Partner savings is not listed: sharing is not ownership. |
| 0:30 | The Nisab card | **Above Nisab**. The **Wealth breakdown** ring: cash 7,347.750 (blue) and assets held for sale 7,000.000 (pink), **201% of Nisab** in the centre. Beside it: debts deducted −100.000, eligible wealth **14,247.750 JOD**, Nisab threshold **7,078.943 JOD**, above Nisab by **7,168.807 JOD**; *Gold-based estimate · 29 Nov 2026*. |
| 0:40 | **How this was calculated → See inputs and sources**: explain two rows | **Family savings**: "You own 40% of this", 4,000 USD, *1 USD = 0.709 JOD · Palestine Monetary Authority, 29 November 2026*, **1,134.400 JOD**. **Land plot for sale**: "Included because you hold it for resale. You own 50% of this.", your valuation of 14,000 JOD on 1 October 2026, **7,000.000 JOD**; the home and car say "Excluded because you use it personally." |
| 1:20 | **The backdated change** (second tab) | Current account → new transaction: expense **2,000 JOD**, "Rent (backdated)", dated **15 October 2026** (or import the CSV). Say: this happened six weeks ago and was only recorded today. |
| 1:50 | Back on the report | **Updating balances** while Sure rebuilds the account's history; the page updates by itself. Then **Estimated Zakat 306.194 JOD**; **How this was calculated** now reads Cash 5,347.750, eligible wealth 12,247.750 JOD. Nothing has to be answered again. |
| 2:30 | Hawl card and **Your wealth against Nisab, day by day** | Hawl **started 20 November 2025** (*Reached Nisab*: the Old savings account was emptied on 1 September, so a new Hawl began) and **completed 10 November 2026**, one Hijri year later. The chart now steps down on 15 October and stays above Nisab, so the Hawl is not broken. Above it, *Hawl completes · 10 Nov 2026* (dashed) and *Report date · 29 Nov 2026* (solid) are told apart, their labels in a small key because the dates are close. Hover or use the arrow keys for any day's figures in both calendars. |
| 3:10 | The calculation in the result card | After the withdrawal, cash 5,347.750 plus 7,000.000 held for sale less 100.000 in debts gives eligible wealth of 12,247.750 JOD and estimated Zakat of 306.194 JOD. The report date and Hawl completion are both shown. Open **See inputs and sources** for the dated evidence and methodology. |
| 3:40 | **View that date** in the result | Past Years opens directly to **20 November 2025 → 10 November 2026**. Its pre-debt wealth chart shows the 15 October step. The card bill was due 25 November, so that anniversary has no debt deduction. The historical dry run gives Nisab of **7,994.572 JOD** and estimated Zakat of **308.989 JOD**. **Back to Zakat** keeps the saved 29 November report and its confirmations. |
| 4:10 | Choose the older years in the list | Each click swaps the year in place. Kept although the money ran out in between: **4 January 2024** (records begin on its first day) Estimated, 190.000 JOD, **Paid**; **24 December 2024** Estimated, 220.000 JOD, **Partly paid**, 120.000 remaining. Each has its own chart; the Zakat paid in January 2024 shows as a small step down. Further down the list, the two estimates: **20 December 2022** **Below Nisab** (3,200 against 3,490, no Zakat due) and **30 December 2021** **Needs review** (no Nisab figure, so *Not worked out*). |
| 4:30 | Record a payment | Green **Record payment**: 308.989 JOD, today → the payment status turns **Paid**, the paid bar fills to 100%, in the year and in its entry in the list. (100 JOD instead shows **Partly paid**, 32% paid, 208.989 remaining.) Close: a year missing a fact says **Needs review** and offers a documented estimate; it never says nothing is due. |

Backup, if there is time: **Add asset** → *Gold*, 120 g, 21k, *Kept as
savings* adds 105 g pure × that day's gold price; **Add cash held
elsewhere** opens Sure's own Add account flow and comes back to the report
with the new account under *New accounts*. Delete the backdated withdrawal
to return to the seeded figures.

## Values to expect

These figures come from the original dry run on seeded data with cached quotes.
All amounts in the table are in JOD.

| View | Cash | Trade | Debt due | Base | Nisab (gold) | Result |
|---|---|---|---|---|---|---|
| Report, 29 Nov 2026, seeded | 7,347.750 | 7,000.000 | 100.000 | 14,247.750 | 7,078.943 | Estimated Zakat 356.194 |
| Report, 29 Nov 2026, after the 15 Oct withdrawal | 5,347.750 | 7,000.000 | 100.000 | 12,247.750 | 7,078.943 | Estimated Zakat 306.194 |
| Past year to 10 Nov 2026, seeded | 7,359.540 | 7,000.000 | 0.000 | 14,359.540 | 7,994.572 | Estimated, 358.989 |
| Past year to 10 Nov 2026, after the withdrawal | 5,359.540 | 7,000.000 | 0.000 | 12,359.540 | 7,994.572 | Estimated, 308.989. **View that date** opens this year in Past Years. |
| Past year to 24 Dec 2024 | 8,800.000 | 0.000 | 0.000 | 8,800.000 | 5,072.484 | Estimated, 220.000; 100.000 paid → Partly paid |
| Past year to 4 Jan 2024 | 7,600.000 | 0.000 | 0.000 | 7,600.000 | 3,964.137 | Estimated, 190.000; 190.000 paid → Paid |
| Estimate to 20 Dec 2022 | 3,200.000 | | 0.000 | 3,200.000 | 3,490.000 (given) | Below Nisab, no Zakat due |
| Estimate to 30 Dec 2021 | 5,000.000 | | 0.000 | 5,000.000 | none given | Needs review, not worked out |

Figures depend on the published quotes for each date; a later report date
uses later quotes.

## If something goes wrong

- **"Updating balances" stays**: the account sync is queued or failed; check
  the worker in the `bin/dev` terminal, or use the **Sync** button the
  report shows.
- **"Getting exchange rates" or "Reading your records" stays**: check that
  the container can reach `api.frankfurter.dev`. Without network, enter an
  exchange rate under How this was calculated → See inputs and sources (it
  marks the result an estimate).
  The Nisab itself waits for a dated gold price: it cannot be typed in.
- **More review rows than expected**: accounts or assets added by hand since
  seeding; leave them out on the report or delete them.
- **Wrong family**: sign out and sign in as `zakat@example.com`.

## Checks run on this branch

The following checks were recorded during the team walkthrough. See
[Task 12](../improvement/PROGRESS.md#task-12--final-submission-validation)
for the individual submission's checks on the final implementation.

| Check | Result |
|---|---|
| Zakat model, controller and request tests, with the demo generator test | 161 runs, 6,928 assertions, 0 failures, 0 errors, 0 skips |
| Zakat system tests (browser journey, the Nisab ring and How this was calculated (demo-style, below Nisab and incomplete, desktop and phone), the Review past years link, the dated report-date and Hawl-completion markers, charts, phone width; Add cash held elsewhere saved through Sure's Add account flow and back on the report) | 3 runs, 85 assertions, 0 failures, 0 errors, 0 skips |
| Full Rails suite (`PARALLEL_WORKERS=3`) | 20,404 runs, 128,930 assertions, 0 failures, 0 errors, 9 skips, last run at `778ebaca0`; not rerun since, as asked: only the tests related to each change |
| RuboCop, erb_lint, Biome, Brakeman | RuboCop: no offenses; erb_lint: no errors in `app/views/zakat_reports`; Biome: the six Zakat controllers are clean (20 upstream controllers this branch doesn't touch have formatter notes); Brakeman: 0 security warnings |

Regression tests that pin the fixes in this round: a past year with no
Nisab for its last day is **Needs review** with no amount, never Nothing due
(model and page); a card bill due at an earlier anniversary stays in that
year after it is paid; a foreign-currency debt uses each anniversary's rate;
a year completed before a later depletion is kept; an unknown opening is
not a verified zero; silver at its own Nisab, a grazing herd and jewelry
beyond custom put **Review needed** ahead of the headline, naming the asset. Then: gold or silver is left out before it was held, and a price entered for a later date is never used (gold takes the day's published price, silver needs a dated price); the Hawl starts from eligible cash without its bank interest (8,000 with 2,000 of interest is 6,000, below a 7,000 Nisab) and says the interest timing needs review; a corrected completion date is the year's end in past years and its payments move with it; property used for work is not counted; the Nisab card's sentence and two bars, and Review past years once beside the chart, are checked in the browser.

```sh
bin/rails test test/models/zakat_assessment test/models/zakat_assessment_test.rb test/controllers/zakat_reports_controller_test.rb test/models/demo/zakat_history_generator_test.rb
bin/rails test test/system/zakat_report_test.rb
PARALLEL_WORKERS=3 bin/rails test      # full suite; more workers exhausted the 7.6 GiB Docker VM here
bin/rubocop && bundle exec erb_lint ./app/views/zakat_reports && npx biome check app/javascript/controllers && bin/brakeman --no-pager
```
