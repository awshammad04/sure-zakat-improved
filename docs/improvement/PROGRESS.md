# Foothill Sidequest individual improvement progress

The independent workspace starts at `hackathon-baseline` (`b7c51fd7dd6c22d14e23396255c4c797e0a4eddc`) from the team’s `feature/zakat` branch. Update this log after every subsequent task with the implementation commit, verification, trade-offs, and open dependencies.

**Completion** — Tasks 01–11 and all three improvement stages are verified and closed as of 14 December 2026. The final implementation for those tasks is `b5cd6b078e682f2fe259ab0a9323bd1eb7be118e`. See the [Product and UX closeout](#product-and-ux-stage) and [currency architecture handoff](CURRENCY_ARCHITECTURE_HANDOFF.md). The [judges' currency architecture stage](#judges-currency-architecture-stage) is closed.

The [Task 12 validation](#task-12--final-submission-validation) reviews the
final implementation and the cumulative change since `hackathon-baseline`.

## Task 01 · Verify historical balances before deciding Hawl or past-year amounts

**Status** — verified and closed on 12 December 2026.

**Implementation commit** — `c4c60a5cf01d629958d7dca95a4fadcaf2836455`.

### Problem

The selected-date report verified each account’s balance and eligibility, while the historical path could carry stored rows forward without the same checks. In the audit, a confirmed transfer in transit temporarily made 8,000 JOD look depleted, restarted the Hawl, and removed a completed year. An unsynced withdrawal or an unanswered interest question could also leave an unsupported historical amount. When uncertainty prevented the year’s dates from being reconstructed, Past Years could lose its entry and display its payment separately.

### Implementation decisions

- Share the balance checks for the report date and historical evaluation. Read opening and reconciliation bases, balances, activity dates, and transfer intervals in batches. Verify dated ownership, interest, and asset purpose before counting historical wealth.
- Treat an in-transit transfer or an unproven balance as an unknown interval. Only verified zero wealth establishes depletion. A later verified zero can support a fresh Hawl, and a previously completed year that predates the uncertainty can still be calculated from its verified records.
- Preserve known Hawl year dates during uncertainty. A remembered year stays selectable as **Needs review**, and an existing payment can identify its year by completion date. Amounts are calculated from current evidence. An unverified wealth figure displays as unavailable and is passed to the chart as a gap.
- Reconcile remembered dates when the underlying records can verify the year again. The existing year-move path moves remembered dates with the year’s payments and estimate.

### Trade-offs and remaining concerns

- Balance revisions prove whether the account’s materialized history covers its writes. While a write remains uncovered, the affected account’s history is treated conservatively until sync. The UI may temporarily leave a past-year amount unavailable.
- The persistence contains start and completion dates. It is populated as identifiable years are viewed. Existing payments can identify years before a first verified visit, and the page warns when the available records cannot establish the full list.
- The existing historical lookback bounds the remembered-date fallback. The read path still has per-account checks, and Past Years adds a locked read to reconcile the saved dates.
- **Resolved in Task 03.** The cycle-correction flow integrates `known_hawl_year_dates` with the existing year-move behavior. Task 03 verified that remembered dates, payments, and manual estimates stay associated through corrections, temporary gaps, and recovery.

### Migration and populated upgrade

[Migration `20261212120000`](../../db/migrate/20261212120000_remember_zakat_hawl_year_dates.rb) adds `zakat_assessments.known_hawl_year_dates` as non-null JSONB with an empty-object default. Keys are ISO completion dates and values are ISO start dates. [Schema](../../db/schema.rb)

The upgrade ran through `bin/rails db:migrate` on a disposable PostgreSQL database loaded from `hackathon-baseline`. Sure’s demo generator and balance materializer populated it with modern and legacy assessments, nine accounts, 18 entries, 1,789 materialized balances, seven account choices, a manual debt, two past-year estimates, and two payments.

Before and after the upgrade, counts and SHA-256 hashes of sorted full rows matched for **1,886 rows across 171 application tables**, including 23 populated tables. All four sequence positions matched. The comparison accounted separately for the migration ledger and the new column. Both existing assessments received the empty JSONB default, and the only new migration version was `20261212120000`. Rails schema dumps produced by the same PostgreSQL runtime differed only in the new column and version. The updated application loaded the migrated assessment and kept both saved payments attached to their years while rate history was unavailable.

### Performance

Uncached SQL calls per warm request on the audit fixture with 1,801 days of history and five completed years. Each scenario was measured over five requests.

| Included accounts | Path | Baseline | Task 01 |
|---|---|---:|---:|
| 1 | Zakat report | 51 | 57 |
| 1 | Past Years | 52 | 60 |
| 10 | Zakat report | 125 | 115 |
| 10 | Past Years | 126 | 117 |

The extra proofs and date reconciliation cost more queries for one account. Batching reduced query growth as accounts were added. Wall times varied while other checks shared the test host.

### Verification

- **Focused Rails suite** — 174 tests, 7,052 assertions, zero failures, errors, or skips.
- **Five year-retention regressions** — 66 assertions passed. They cover stale balances with an attached payment, an unpaid year with unanswered interest, an existing payment with no remembered start, an in-transit chart gap, and a competing later anniversary caused by an unverified opening. After a backdated withdrawal and sync, the year recalculated from 220.900 to 195.900 JOD and retained its 50.000 JOD payment.
- **Zakat browser suite** — three tests, 85 assertions, zero failures, errors, or skips.
- **Lint** — RuboCop, ERB lint, and `git diff --check` passed for the changes.
- **Full Rails suite** — `bin/rails test --seed 49029` completed 20,449 tests with 129,453 assertions, zero failures, zero errors, and nine skips. The 13 implementation files matched the tested checkout after normalizing line endings.

### Affected files

- Historical reads and calculation — [cash reader](../../app/models/zakat_assessment/cash_reader.rb), [evaluation](../../app/models/zakat_assessment/evaluation.rb), and [assessment](../../app/models/zakat_assessment.rb).
- Past Years flow — [controller](../../app/controllers/zakat_reports/past_years_controller.rb), [year list](../../app/views/zakat_reports/past_years/index.html.erb), [year detail](../../app/views/zakat_reports/past_years/_year.html.erb), and [report copy](../../config/locales/views/zakat_reports/en.yml).
- Persistence and methodology — [migration](../../db/migrate/20261212120000_remember_zakat_hawl_year_dates.rb), [schema](../../db/schema.rb), and [Zakat guide](../zakat/README.md).
- Regression coverage — [past-year model tests](../../test/models/zakat_assessment/past_years_test.rb), [legacy assessment tests](../../test/models/zakat_assessment_test.rb), and [report request tests](../../test/controllers/zakat_reports_controller_test.rb).

## Task 02 · Use the same dated FX for the same calculation

**Status** — verified and closed on 12 December 2026.

**Implementation commit** — `7f435e12a6e8712005b84447ebe458f8c151afdb`.

### Problem

The selected-date report used a dated provider quote or manual rate. Hawl detection and Past Years could use a separate numeric series for the same date, ignoring the manual rate and dropping the source and quote date when showing the result.

### Implementation decisions

- Resolve the report date, each day of the Hawl timeline, and each past-year anniversary through one rate resolver. It prefers an applicable manual override, then a usable single-date provider answer for the requested date, then the latest eligible cached observation. JOD remains the calculation currency, and the existing providers and their order are preserved.
- Return the rate with its source, observation date, and available retrieval timestamp. Both views use the same provenance formatter and the same JOD rounding rule. Series fallbacks are labeled as estimates because a series can repeat a price on days without a publication.
- Apply manual rates on their stated date and the next five days, inclusive. A manual rate can affect the Hawl start if the search uses it after the last verified zero and through the Nisab crossing. Sure labels that timing as estimated. An override used only after the crossing can affect an amount valued during its validity window. Once expired for a valuation date, it cannot set that date's rate. Its earlier evidence can still support an earlier crossing.
- Keep Task 01's verification ahead of conversion. An override cannot verify a stale balance, resolve ownership or interest, or turn a transfer gap into zero. Hawl year persistence still retains years and payments during uncertainty.

### Trade-offs and performance

- The historical scan loads rate evidence once per currency in the window. Anniversary lookups reuse the batch when the currency was already loaded. Only explicitly requested dates can enqueue single-date work. Provider calls remain in the existing background job.
- Amounts and timings derived from a series can be refined when a usable single-date answer becomes available. The source and estimate state show which evidence was used. The chart's illustrative debt series still uses the report date's debts and rate as described in the methodology. Past Years values actual anniversary debts with that date's rate.
- No migration or provider configuration change is required.

### Verification

- **Baseline policy and expiration** — The original `rate_override_for` accepted an entered date from the valuation date minus five days through the valuation date, inclusive. The resolver still uses that rule. The boundary regression checks the day before entry, each valid day, and day six using both single-date and batch resolution.
- **Series quote refinement** — A USD holding was assessed from the series on 4 December 2026 and as a past anniversary from a later report date. Both paths initially returned an estimated 177.500 JOD. After an exact quote arrived, both returned 195.000 JOD with the same provider, quote date, retrieval timestamp, and exact status.
- **Closure regression suite** — 38 rate and past-year tests and 255 assertions passed with zero failures, errors, or skips.
- **Full Rails suite** — `bin/rails test --seed 49029` completed 20,454 tests with 129,552 assertions, zero failures, zero errors, and nine skips. The skip count matches Task 01. The 21 changed application, configuration, database, and test files since `hackathon-baseline` matched the tested checkout after normalizing line endings.
- **Focused Zakat Rails suite during implementation** — 178 tests and 7,124 assertions passed with zero failures, errors, or skips before the closure regressions were added.
- **Rate resolver and Frankfurter adapter** — 39 tests and 132 assertions passed. Coverage includes the date boundaries, conflicting single-date and series quotes, and one rate-cache query for a window with zero extra queries for a cached date.
- **Zakat browser suite** — three tests and 85 assertions passed.
- **Report and Past Years parity** — the request regression renders 230.000 JOD on both pages with the same override date and linked source. The calculation regression checks 198.000 JOD on both paths with a USD debt and leaves the wealth unavailable after a balance write that has yet to sync. The Hawl regression moves the start to a valid manual-rate day and uses the published rate for the anniversary after expiry.
- **Lint** — RuboCop, ERB lint, and `git diff --check` passed for the changed files.

### Affected files

- Calculation and sourcing — [rates](../../app/models/zakat_assessment/rates.rb), [evaluation](../../app/models/zakat_assessment/evaluation.rb), [policy](../../app/models/zakat_assessment/policy.rb), and [rate source documentation](../../app/models/zakat_assessment/rate_source.rb).
- Report and history display — [provenance helper](../../app/helpers/zakat_reports_helper.rb), [report details](../../app/views/zakat_reports/_details.html.erb), [Hawl timeline](../../app/views/zakat_reports/_hawl_timeline.html.erb), [past-year detail](../../app/views/zakat_reports/past_years/_year.html.erb), and [report copy](../../config/locales/views/zakat_reports/en.yml).
- Methodology and regressions — [Zakat guide](../zakat/README.md), [rates](../../test/models/zakat_assessment/rates_test.rb), [evaluation](../../test/models/zakat_assessment/evaluation_test.rb), [assets](../../test/models/zakat_assessment/assets_test.rb), [past years](../../test/models/zakat_assessment/past_years_test.rb), and [report requests](../../test/controllers/zakat_reports_controller_test.rb).

## Task 03 · Use the same Hawl cycles across the report and Past Years

**Status** — verified and closed on 12 December 2026.

**Implementation commit** — `63259d8374528b0044a97cb4d27154b5d841d464`.

### Implementation decisions

- Use one cycle sequence for the report, its day-by-day chart, and every completed year. Each completion-date correction belongs to its original Nisab crossing and annual cycle number. A corrected completion starts the next cycle, whose calculated anniversary still comes from the original crossing.
- Calculate the nth anniversary directly from the Hijri month and day of that crossing. This keeps a local sighting correction specific to its year. It also preserves day 30 when a later year has it again after an anniversary fell on day 29 in a shorter month. The same crossing and cycle number keep the year identifiable when either boundary is corrected. [Hawl methodology](../zakat/README.md#6-hijri-calendar-and-the-hawl)
- Under the assessment lock, save or clear the correction and move the year's payments, manual estimate, and `known_hawl_year_dates` together. Update the remembered start of the following year as well. Reject a date that would cross the following completion or merge another year's saved records. Forms rendered before a date change ask the user to review the current year before saving.
- Keep the most recent completed year on the report between anniversaries. If a correction delays a completion, show that cycle as in progress from its calculated anniversary until the corrected day. Past Years lists a year from its effective completion date, and payments for a later completion remain visible separately on an earlier report.

### Migration

[Migration `20261212130000`](../../db/migrate/20261212130000_add_zakat_hawl_due_date_corrections.rb) adds a non-null JSONB correction map with an empty-object default. Existing single-cycle corrections are read from their original fields and moved to the map when edited. The migration leaves the existing payment, estimate, and remembered-date rows in place.

The populated upgrade ran via `bin/rails db:migrate` on a disposable clone at version `20261212120000`. It contained the Task 01 populated demo data, including modern and V1 assessments, nine accounts, 18 entries, 1,789 balances, seven account choices, a manual debt, two payments and three estimates. The clone included a saved completion correction with a payment and manual estimate, plus two remembered boundaries.

Counts and SHA-256 hashes of sorted pre-existing row data matched for **1,887 rows across 171 tables**, including 23 populated tables. All four sequence states matched. The migration ledger added only `20261212130000`, and both existing assessments received the empty correction map. PostgreSQL schema dumps differed only in the new column and schema version.

The upgraded application read the existing correction and kept both paid years visible during missing rate history. Revising the migrated correction moved its existing payment, manual estimate, and remembered boundary together. The following year's remembered start moved with that boundary, and its payment and completion date stayed on 24 December 2024.

### Verification

- **Focused Rails suite** — 178 tests, 7,236 assertions, zero failures, errors, or skips. The request regressions exercise consecutive corrections, fresh reads after reload, calculated and corrected anniversary boundaries, earlier report dates, legacy correction compatibility, temporary gaps and recovery, stale payment forms, and rollback after payment and estimate rows have been moved.
- **Zakat browser suite** — three tests and 85 assertions passed with zero failures, errors, or skips. The final rerun used direct test service addresses and loopback Redis.
- **Lint** — RuboCop and ERB lint passed for the changed files. `git diff --check` passed. All 16 changed application, configuration, database, and test files matched the tested checkout after line-ending normalization.
- **Initial full Rails run** — `bin/rails test --seed 49029` completed 20,458 tests and 129,638 assertions with three failures, six errors, and nine skips.
- **Affected-case rerun** — the nine exact cases passed on Task 02 (`c0ad143ec`) and Task 03 in separate disposable test databases with healthy Redis. Each run had 59 assertions and zero failures, errors, or skips.
- **Full rerun over the Docker network** — 20,458 tests and 129,459 assertions with zero failures, 25 Redis connection errors, and nine skips. This run reproduced the Redis connectivity problem while all three original assertions passed.
- **Full release verification** — `bin/rails test --seed 49029` passed with **20,458 tests, 129,666 assertions, zero failures, zero errors, and nine skips**. The run used four workers, a fresh disposable PostgreSQL test database, and a real Redis server on the Rails container's loopback interface. All 125 sampled fresh Redis connections succeeded.

| Prior failure | Investigation |
| --- | --- |
| Daily web usage redirect and six cash-flow and balances errors | The self-hosted check redirected to the Redis configuration page when its connection failed. The six errors were direct Redis connection timeouts. All seven passed after Redis connectivity recovered. |
| Admin OAuth revocation assertion | Doorkeeper compares the stored revocation timestamp with the current UTC clock. The unchanged assertion passed on both revisions. The original trigger remains unconfirmed. |
| SnapTrade authorized-state assertion | The original response rendered the ready-to-authorize status. The authorization check depends on an active token, and the fixture sets a one-hour expiry. The unchanged assertion passed on both revisions. The original trigger remains unconfirmed. |

## Task 04 · Prefer recorded historical calculations to manual estimates

**Status** — verified and closed on 13 December 2026.

**Implementation commit** — `2edcf390c9571a3cffcb627305c2254ac6cb09d0`.

**Release verification commit** — `ae21eb38761b5c132e591fc5bb7e0a59f2cd1d6c`.

### Implementation decisions

- [PastYearReview](../../app/models/zakat_assessment/past_year_review.rb) uses the recorded calculation when it supplies an amount, including zero below Nisab. A saved estimate supplies the calculation while the records leave the amount open.
- The year list, detail, payment status, payment progress, and remaining balance use the selected calculation. Incomplete record evidence stays visible. Saved estimates keep their figures, documented basis, and removal action when the records take priority.
- Selection happens when the page is read. The estimate and payment records keep their existing Hawl year associations through synchronization. [Past Years methodology](../zakat/README.md#6c-past-hawl-years-r16)

### Verification

- **Before the change** — both new request regressions reproduced the issue on Task 03. After sync the list still showed the manual 40.000 JOD as fully paid, and a separate recorded year below Nisab still showed the manual 200.000 JOD as due.
- **Synchronization regression** — the 40.000 JOD estimate covered the unverified period. After synchronization the record calculation became 195.900 JOD across the page, with the same 50.000 JOD payment and 145.900 JOD remaining. The original estimate figures, documented basis, and payment data stayed with the year. The zero-amount regression also retained its payment history while showing **No Zakat due**.
- **Focused Rails suite** — 204 tests and 7,367 assertions passed with zero failures, errors, or skips. The suite includes the existing Zakat, Hawl correction, historical FX, Frankfurter, and demo regressions.
- **Zakat browser suite** — three tests and 85 assertions passed with zero failures, errors, or skips.
- **Lint and checkout** — RuboCop, ERB lint, and `git diff --check` passed. The eight changed application, configuration, and test files matched the tested checkout after normalizing line endings.
- **Closeout precedence rerun** — both request tests passed with 50 assertions. A saved estimate supplied the unavailable amount, and a verified zero took precedence over the saved estimate.
- **Full release verification** — `bin/rails test --seed 49029` passed with **20,460 tests, 129,719 assertions, zero failures, zero errors, and nine skips**. The suite ran with four workers, a fresh disposable PostgreSQL test database, and loopback Redis. All 126 fresh Redis health checks passed.

## Task 05 · Open the completed Hawl year in Past Years

**Status** — verified and closed on 13 December 2026.

**Implementation commit** — `5aed147eeb836aac60e5360c5653995571fa5d0a`.

### Implementation decisions

- **View that date** in the report result and **View the Hawl date** in the calculation details open the existing Past Years view with the effective completion date in `year`. The existing view evaluates the selected year on its anniversary and uses the year picker for other historical dates.
- **Back to Zakat** returns to the saved report with the original date, coverage confirmation, and debt confirmation. **Change date** in the report header opens the form that explicitly saves a different report date. Confirmations stay scoped to the date they were given for. [Report navigation](../zakat/README.md#6-hijri-calendar-and-the-hawl)

### Verification

- **Before the change** — the request regression found no link to the corrected year in Past Years. Clicking the shortcut in the browser returned to the main report instead of opening the historical detail.
- **Focused Rails suite** — 205 tests and 7,394 assertions passed with zero failures, errors, or skips, including the existing Zakat, Hawl correction, historical FX, estimate precedence, Frankfurter, and demo regressions. The new request case opens a corrected completion date, checks the anniversary's amount against the later report's different FX amount, and verifies the saved date and confirmation fields on return.
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed with four tests and 108 assertions, zero failures, errors, or skips. The new case follows the completion link, picks an earlier year, uses browser Back, and returns to the saved report with its confirmations. Saving through the explicit date drawer then changes the report date and asks for confirmations for the new date.
- **Lint** — RuboCop, ERB lint, and `git diff --check` passed for the changed files.

### Browser investigation

- The initial browser command also loaded unrelated system tests. The sync-cancellation case failed on the same missing flash notice when rerun by itself on Task 04 (`ae21eb387`) and Task 05. The baseline Rails log shows the cancellation redirecting to Accounts.
- The first direct Zakat rerun passed the new navigation case. The existing account and property case timed out while waiting for the dashboard heading during sign-in. The screenshot showed the signed-in dashboard by the time it was captured. All four cases passed after the full suite finished in a fresh test database, using their original assertions and waits.

## Historical Data Integrity stage

**Status** — Tasks 01–05 verified and closed on 13 December 2026.

**Full release verification** — `bin/rails test --seed 49029` passed with **20,461 tests, 129,748 assertions, zero failures, zero errors, and nine skips**. The skip count matches Task 04. The run used four workers, a fresh disposable PostgreSQL test database, and loopback Redis. All 220 fresh Redis health checks passed. The 34 application, configuration, database, and test files changed since `hackathon-baseline` matched the tested snapshot after line-ending normalization.

| Task | Behavior carried forward |
| --- | --- |
| 01 · Historical balance verification | Unproven balances and transfer gaps stay unknown. Remembered Hawl years and their payments stay visible while the records recover. |
| 02 · Dated FX | The report, chart and Past Years use a shared resolver with the same date rules and provenance. |
| 03 · Hawl cycles | Anniversaries use the original Nisab crossing. A correction applies to one cycle and moves its payments, estimate and remembered dates atomically. |
| 04 · Historical estimate precedence | A verified recorded amount, including zero, takes priority. A saved manual estimate fills an unavailable amount and keeps its documented basis and payment history. |
| 05 · Historical navigation | Completion-date links open the selected year in Past Years. The saved report and its date-specific confirmations are preserved until the user explicitly changes the date. |

The populated upgrade checks for Tasks 01 and 03 are recorded above. Tasks 04 and 05 require no schema changes.

### Remaining concerns

- Historical amounts can remain unavailable until balance synchronization or missing inputs resolve. Remembered dates are bounded by the existing historical lookback.
- A usable dated quote can refine an amount that used an estimated FX series. The views show the source of the rate used.

## Task 06 · Background job and rate recovery

**Status** — verified and closed on 13 December 2026.

**Implementation commit** — `dbcca5ede1360b2d3a55a37c83fc9cdf046865c9`.

**Baseline** — the closed Historical Data Integrity stage at `756a1de5f`.

### Implementation decisions

- The report and Past Years share the same eligibility check and enqueue path. A direct Past Years visit can request missing series or a quote for a completed anniversary. A cache lock coalesces overlapping requests for one assessment, and the worker recomputes which work is still due before contacting a provider.
- A failed, invalid, or older answer preserves the usable cached quote and its original retrieval time. Failed series refreshes preserve existing coverage. The existing quote table holds retry markers alongside preserved answers or series coverage, without a schema change. A legacy series marker with no matching observation can be fetched again.
- The pages show loading before the first answer and unavailable while there is a failed fetch without usable coverage. Covered years remain calculable when an extension fails, and uncovered days stay unknown. The job broadcasts when the selected quote, chart data, or availability changes. A repeat failure or a successful check with the same quote leaves the page alone.
- Provider diagnostics record transient failures and invalid data with the provider, date or window, and family context. The existing providers, provider order, JOD conversion, and dated manual overrides still drive the calculation. [Rate methodology](../zakat/README.md#4-currencies-quotes-and-the-jod-conversion)

### Trade-offs

- Transient failures can be retried after five minutes. Unsupported, invalid, and empty answers wait a day. Recovery is triggered by a later report or Past Years visit after cooldown. The worker still caps single-date work at 12 pairs and dates per run.
- The queue lock is per assessment and expires if a job is lost. Different assessments can request the same public market data concurrently. The shared cache keeps the stored evidence, and the worker rechecks cached single-date answers before fetching.

### Verification

- Regression coverage exercises direct navigation, a missing anniversary quote, repeated visits while queued and during cooldown, provider failure and recovery, empty series, retained coverage, and refresh suppression when the displayed evidence stays the same. [Report requests](../../test/controllers/zakat_reports_controller_test.rb), [rate tests](../../test/models/zakat_assessment/rates_test.rb), [Hawl tests](../../test/models/zakat_assessment/debts_and_hawl_test.rb)
- **Focused Rails suite** — 211 tests and 7,460 assertions passed with zero failures, errors, or skips. The suite includes the prior Zakat, Frankfurter, and demo regressions.
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed with four tests and 108 assertions, zero failures, errors, or skips.
- **Lint** — RuboCop and ERB lint passed for the changed files. `git diff --check` passed.
- **Test checkout** — The first full run exposed Windows line endings in the disposable Linux checkout's provider snapshots. The six Mercury snapshot tests passed after normalization. All 17 changed application, configuration, and test files matched the normalized test checkout by SHA-256.
- **Full Rails suite** — `bin/rails test --seed 49029` passed with **20,467 tests, 129,815 assertions, zero failures, zero errors, and nine skips**. The run used six workers, disposable PostgreSQL, and loopback Redis. The skip count matches the previous stage.

## Task 07 · Database snapshot consistency

**Status** — verified and closed on 13 December 2026.

**Implementation commit** — `ee1ffb3fd0b8e5cc098225119e1285e7dcdec827`.

**Baseline** — Task 06 closeout at `bbab50410`.

### Implementation decisions

- Start a PostgreSQL Repeatable Read transaction with the request query cache disabled, then load a fresh assessment and its inputs. Balance revision proofs, cash, valuations, ownership, debts, transfers, cached rates and history all come from that snapshot. The read explicitly requests its isolation level and rejects joining a Read Committed transaction.
- Materialize anniversary amounts, payments, and estimates before ending the Past Years snapshot. Save remembered dates afterward with a conditional update against the report dates, rate overrides and remembered dates the read used. An overlapping correction or newer reconciliation wins the write. The date and payment movement rules still apply together.
- The current report reads its timeline and visible inputs. Past Years and the rate job calculate the anniversary amounts. Account and asset share drawers read the selected account, choice, date and cached rate under the existing balance revision proof.
- Resolve provider configuration before the read and close the rate job's first snapshot before it calls providers. Open a fresh snapshot afterward to compare the relevant rate evidence and visible state. No migration is needed. [Snapshot boundaries](../zakat/README.md#11-architecture)

### Trade-offs

- Anniversary queries run inside the historical snapshot, so that transaction includes the calculation of the requested years. The main report and share drawers use narrower reads, and liability coverage is checked once per debt reader across all dates.
- A page may show the last committed state as of its snapshot while another request commits a correction or sync. It displays a consistent set of figures and dates. Remembered-date reconciliation can be deferred to a later visit if the conditional write loses to an update.

### Verification

- Real PostgreSQL connections and controlled pauses proved that a commit changing cash, ownership, a property valuation, a materialized card bill, the report date and FX cannot split one evaluation across revisions. A concurrent Hawl correction also preserved the old read's payment and estimate, and the old reconciliation did not overwrite the correction. Further tests checked isolation enforcement, provider calls outside transactions, and share previews before and after materialization. [Concurrency tests](../../test/models/zakat_assessment/snapshot_concurrency_test.rb), [report requests](../../test/controllers/zakat_reports_controller_test.rb)
- **Focused Rails suite** — 216 tests and 7,505 assertions passed with zero failures, errors, or skips. The four snapshot tests also passed independently with 31 assertions.
- **Browser investigation** — The first browser run reached the new saved date but missed the date-save notice. The historical navigation case passed in isolation with 23 assertions. [Task 11 follow-up](#task-11-follow-up)
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed on rerun with four tests and 108 assertions, zero failures, errors, or skips.
- **Lint and checkout** — RuboCop, ERB lint, and `git diff --check` passed. All 19 changed application and test files matched the normalized disposable checkout by SHA-256.
- **Full Rails suite** — `bin/rails test --seed 49029` passed with **20,472 tests, 129,859 assertions, zero failures, zero errors, and nine skips**. The run used six workers, disposable PostgreSQL, and loopback Redis. The skip count matches Task 06.

## Task 08 · Architectural duplication and performance

**Status** — verified and closed on 13 December 2026.

**Implementation commit** — `1bb17832dcdb79929cae2232e42c42b392ca985a`.

**Baseline** — Task 07 closeout at `1ba7bd449`.

### Implementation decisions

- The report date, share drawers, and Hawl history use the same balance-evidence reads. The reader batches accounts by window and returns each account's own applicable basis, materialized balance rows, and settled activity. It reads the latest basis on or before the window start and the later bases within the window. Cash verification applies the same checks to the report date and every historical day.
- An evaluation uses revision counters from account rows already loaded in its Repeatable Read snapshot. Callers outside the snapshot still read the counters afresh. Ownership fractions are calculated once per evaluation, and the daily cash scan uses the shared verification result directly.
- The pure Policy calculation supplies the non-negative base and JOD rounding for the report, anniversary amounts, and manual estimates. The report and anniversaries share dated debt conversion, and gold valuation and Nisab share the ounce-to-gram calculation. Existing quote resolution, eligibility, and estimate precedence still apply.

### Measurement method

Reused the original F8 audit fixture's 1,801 days, five completed Hawl years, and ten 8,000 JOD cash accounts. For the one-account case, one account was included and the other nine were explicitly excluded. Both revisions used the same frozen date, seeded gold series, confirmed inputs, and PostgreSQL and Redis services. The fixture asserted 200.000 JOD per year with one account and 2,000.000 JOD per year with ten accounts.

The run order was baseline, Task 08, Task 08, baseline. Each run warmed both paths twice, then timed seven requests per path, giving 14 measured requests per row and revision. SQL counts and execution time come from Active Record events and exclude cached statements, schema reads, and transaction control. Request time includes rendering. Snapshot time runs from PostgreSQL `BEGIN ISOLATION LEVEL REPEATABLE READ` through `COMMIT`. Times are medians in milliseconds.

| Accounts | Path | SQL queries | Request time | Repeatable Read duration | SQL execution time |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Report | 30 → 25 | 264.95 → 249.79 | 126.74 → 96.10 | 15.97 → 14.23 |
| 1 | Past Years | 31 → 26 | 282.28 → 228.43 | 140.91 → 99.37 | 15.80 → 13.00 |
| 10 | Report | 85 → 26 | 656.66 → 435.79 | 496.67 → 289.71 | 39.35 → 16.06 |
| 10 | Past Years | 86 → 27 | 647.85 → 413.63 | 499.12 → 292.51 | 38.62 → 14.62 |

In the ten-account report, queries against entries, valuations, and balances fell from 59 to 10. Reading the existing snapshot counters removed the ten separate revision queries.

### Trade-offs

- The SQL uses grouped activity and Postgres `DISTINCT ON` for dated evidence. The as-of path requests a one-day window, and a historical read still materializes the balance rows needed for its bounded window. Provider calls and the calculation policy stay outside the evidence reader.
- The one-account report saved five SQL calls and about 31 ms inside the snapshot. Its median request time improved by about 15 ms and the observed ranges overlap. The ten-account paths each saved 59 SQL calls and about 207 ms of snapshot time. No migration is required.

### Verification

- All four benchmark runs verified the five completed years and their amounts. The query regression confirms that adding accounts leaves the number of cash-evidence queries constant. The arithmetic regression checks that the report, anniversary and saved estimate agree at a half-fils rounding boundary. [Current report tests](../../test/models/zakat_assessment/evaluation_test.rb), [Past Years tests](../../test/models/zakat_assessment/past_years_test.rb)
- **Focused Rails suite** — 218 tests and 7,521 assertions passed with zero failures, errors or skips. The suite includes the Tasks 01–07 regressions.
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed with four tests and 108 assertions, zero failures, errors or skips.
- **Lint and checkout** — RuboCop and `git diff --check` passed. All nine changed application and test files matched the measured checkout by SHA-256.
- **Full Rails suite** — `bin/rails test --seed 49029` passed with **20,474 tests, 129,874 assertions, zero failures, zero errors, and nine skips**. The run used six workers, disposable PostgreSQL, and loopback Redis. The skip count matches Task 07.

## Reliability and Architecture stage

**Status** — Tasks 06–08 verified and closed on 13 December 2026.

### Cumulative performance against `hackathon-baseline`

Reran the 1,801-day F8 fixture on the exact hackathon tag (`b7c51fd7d`) and the Task 08 implementation (`1bb17832d`) using their matching schemas on the same disposable PostgreSQL and Redis services. The four runs used the order hackathon, Task 08, Task 08, hackathon. Each run warmed both request paths twice and measured seven requests per scenario, giving 14 measured requests per row and revision. Both revisions returned five completed years with the same expected amounts of 200.000 JOD per year for one account and 2,000.000 JOD per year for ten accounts.

This closeout cleared the in-process SQL result cache before each measured request and kept caching within requests. SQL counts and elapsed SQL time exclude cached results, schema queries, and transaction statements. Request time includes rendering. Snapshot duration covers `BEGIN ISOLATION LEVEL REPEATABLE READ` through `COMMIT`. The separate Task 01 and Task 08 tables retain their original measurement methods. Times below are medians in milliseconds.

| Accounts | Path | SQL queries | Request time | Repeatable Read duration | SQL execution time |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Report | 71 → 60 | 215.14 → 220.89 | 57.34 → 88.75 | 26.30 → 24.10 |
| 1 | Past Years | 54 → 61 | 214.30 → 218.83 | 56.66 → 90.71 | 21.64 → 23.63 |
| 10 | Report | 126 → 61 | 355.37 → 375.67 | 207.82 → 249.84 | 45.33 → 24.98 |
| 10 | Past Years | 127 → 62 | 327.16 → 373.54 | 195.76 → 255.00 | 44.29 → 24.55 |

Both ten-account paths saved 65 SQL queries and about 20 ms of median SQL time. All four median requests took longer, and the observed request ranges overlap in every scenario. The one-account Past Years request added seven SQL queries. The hackathon snapshot ended before the anniversary detail reads. The current historical snapshot includes those reads along with payments and estimates, so the snapshot durations cover different work. These timings describe the cached-rate F8 cash fixture.

### Architecture decisions

- The report and Past Years share one scheduling check. The rate worker retains usable quotes and coverage, tracks retry backoff separately, and refreshes open pages when the rate evidence or availability changes. Existing providers and quote precedence remain the source of dated FX. [Task 06](#task-06--background-job-and-rate-recovery)
- The current report and Past Years each read from one Repeatable Read snapshot. Payments and estimates join the historical read, while remembered dates use a conditional write after the snapshot and provider calls run outside it. Balance revision checks continue to govern whether a materialized balance can be used. [Task 07](#task-07--database-snapshot-consistency)
- Current and historical balance proofs share batched evidence reads. Dated debt conversion, gold conversion, the non-negative base, and JOD rounding each have one calculation path. Policy remains a pure calculation over inputs that the readers supply. [Task 08](#task-08--architectural-duplication-and-performance)

### Trade-offs and remaining concerns

- The grouped reads reduce round trips. Historical evaluation still loads the balance rows in its bounded window, and annual amounts, payments, and estimates keep the historical snapshot open through their reads. With a concurrent correction the page can show the coherent previous snapshot until the next visit. The conditional write protects the corrected dates.
- Rate recovery depends on a later visit after cooldown. Separate assessments can request the same public rate concurrently. A usable dated quote can refine an amount that used an estimated series, and an unsynced balance or missing input can still leave a historical amount unavailable. The views show the relevant provenance or review state.
- The intermittent date-save notice remains open for Task 11. The isolated case and browser-suite rerun passed during Task 07, and all four browser tests passed for Task 08. [Task 11 follow-up](#task-11-follow-up)

### Stage verification

- The cumulative checkout passed **20,474 Rails tests and 129,874 assertions**, with zero failures, zero errors, and nine skips. The 218 focused tests, four Zakat browser tests, RuboCop, and `git diff --check` also passed. All 51 changed application, configuration, database, and test files since `hackathon-baseline` matched the validated Linux checkout after line-ending normalization.
- Regressions cover rate backoff and recovery, concurrent financial and Hawl date writes, and cash-evidence query scaling and JOD rounding. Tasks 06–08 require no migration. The two schema changes since `hackathon-baseline` and their populated-upgrade results are recorded under Tasks 01 and 03.

## Task 09 · Historical debt and payment semantics

**Status** — verified and closed.

**Implementation commit** — `f91176e14188b9aec867cae9f89d6b99cebff066`, based on Task 08 closeout `1b6726ba6`.

**Release verification commit** — `ef42f2309181751de3a5693e46fbd1faf796cbee`.

### Product decisions

- Past Years explicitly states that payments and remaining amounts use **today as an inclusive payment cutoff**, independently of the saved report date and anniversary. Later payments can settle an earlier year's obligation. The year picker, selected year, manual-estimate years and unmatched payments share that cutoff. Rows after the cutoff are retained, not deleted.
- A manual debt continues to apply from its due date onward. Editing it recalculates affected historical assessments. The edit drawer and removal confirmation now explain that removing it also removes its past deductions and can increase Zakat due; it does not record repayment. Saved Zakat payments, estimates and their documented bases, account entries and balances remain intact. No repayment history is inferred or introduced.
- Both Hawl charts now explicitly show **wealth before debts**, the existing evidence used to establish the Hawl. Report-date debt amounts and exchange rates are no longer projected backward into that series. Each report and anniversary still deducts debts due and unpaid on its own date at its own rates. The chart, readout, legend, accessible description and table use the same meaning.
- Historical debt totals now follow the report's existing completeness rule: an unresolved debt or missing debt conversion leaves the total and eligible base unavailable. Individual known deductions remain visible. The calculation continues to withhold Zakat due while evidence is incomplete; a partial sum is no longer displayed as the complete debt total.

### Architecture and preservation

- The cutoff is part of the existing in-memory Past Years snapshot. Filtering payments happens inside the same Repeatable Read transaction as anniversary calculations and saved estimates. Remembered-date reconciliation remains a conditional write after the snapshot.
- Report and anniversary debt totals share one completeness-and-sum calculation. Existing debt readers, dated conversion, non-negative Policy base, Nisab comparison, estimate precedence and half-up JOD rounding remain the calculation paths.
- The daily series carries wealth and Nisab, with unknown days retained as gaps. Removing the illustrative debt projection avoids reconstructing card statements or fetching debt rates for every historical day. Batched cash evidence, balance revisions, dated ownership, transfer-gap handling, Hawl cycles, correction locks and background rate recovery remain in place.
- Both charts reuse one `DS::Table` partial and comparison formatter. No design-system styles, dependency changes, migrations or new persisted models are needed.

### Verification

- **Task 08 reproduction** — the four new request scenarios failed on the unchanged Task 08 application, with no errors or skips. The foreign-currency case showed 8,756.000 JOD on the old chart while anniversary wealth was 8,836.000 JOD: it had projected the later report's 80.000 JOD debt conversion into the earlier year instead of distinguishing wealth from the anniversary's 70.900 JOD deduction.
- **Affected scenarios** — coverage includes payments before, on and after the report date, the inclusive cutoff and retention of later-dated rows, manual-estimate and unmatched-payment years, debt removal with saved payments and estimates, a bill paid after its anniversary, dated foreign-currency deductions, debts exceeding wealth, and unresolved or unconvertible debts. Existing unknown-balance, transfer-gap, concurrency, correction, rate-recovery, query-scaling and rounding regressions remain in the focused suite.
- **Focused Rails suite** — 224 tests and 7,613 assertions passed with zero failures, errors or skips, including the Task 01–08 regressions.
- **Lint and checkout** — RuboCop passed for eight Ruby files and ERB lint passed for five templates. Biome lint passed for all 169 JavaScript files; the changed chart controller passed the format check. `git diff --check` passed. All 15 Task 09 application, locale and test files, and all 56 cumulative application, configuration, schema and test files since `hackathon-baseline`, matched the disposable Linux checkout by SHA-256 after line-ending normalization.
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed with four tests and 110 assertions, zero failures, errors or skips. The cutoff remains visible through year-picker navigation, and the chart readout identifies wealth before debts.
- **Security analysis** — `bin/brakeman --no-pager` passed with zero errors and zero security warnings; the eight existing ignored warnings were unchanged.
- **Test environment** — release verification uses a disposable Git export with `core.autocrlf=false`. Windows newline conversion in the earlier export caused unrelated provider snapshot and generator-template comparisons to fail. Re-exporting preserves the repository's original fixture bytes, including intentionally encoded CSV fixtures, without changing repository files. Concurrent validation was stopped after resource pressure; the final release run runs alone against disposable PostgreSQL and loopback Redis.
- **Full Rails suite** — `bin/rails test --seed 49029` passed with **20,480 tests, 129,969 assertions, zero failures, zero errors and nine skips**. The final run used six workers, disposable PostgreSQL and loopback Redis. The skip count matches Task 08.

### Trade-offs and remaining concerns

- Past Years shows payment settlement through today, not payment status frozen at the saved report date. Its amount due remains the live calculation for the anniversary from the currently available evidence.
- Manual debts still have no settlement timeline. Removing a repaid manual debt can change earlier assessments; the product now explains that consequence instead of silently treating removal as a dated repayment.
- Charts explain the Hawl's pre-debt wealth evidence, not daily historical debt balances or daily Zakat due. Actual anniversary deductions and any missing debt evidence remain in the year's calculation.
- The existing Task 11 date-save notice investigation remains separate and unchanged.

## Task 10 · Privacy mode and empty-state navigation

**Status** — verified and closed.

**Implementation commit** — `6e4bc47319a9d3a2d0dcca528e367e42ed57da9c`, based on Task 09 closeout `837cbfde8`.

### Product and architectural decisions

- Zakat uses Sure's existing privacy preference, toggle and masking classes. Payment totals, remaining amounts, paid-so-far figures, progress, supporting notes, Nisab and rate figures, historical tables and share-value explanations now follow that contract. The chart retains the existing shared private tooltip and private numeric axis.
- Financial amount and quantity inputs, payment notes and estimate-basis fields use the existing interactive privacy class. Their values are masked while labels, dates, links and save/remove controls stay usable. Revealing values restores the same precision; privacy toggling does not change calculations, stored values or payment associations.
- An empty report reuses the existing `DS::Link` Past Years partial when its own assessment contains remembered Hawl dates, payments or manual estimates. A first visit without saved history retains the existing single account-creation action. Another user's saved records do not expose the link.
- The history predicate runs only for an empty report and inside its existing Repeatable Read snapshot. Remembered dates can answer without a query; otherwise the existing scoped payment and estimate associations use existence checks. Populated reports add no history queries or anniversary calculations.
- No new privacy state, components, design-system styles, dependencies, storage models or migrations are introduced. Financial policy, balance proofs, dated FX, Hawl corrections, estimate precedence, payment cutoff and historical reconciliation keep their Tasks 01–09 paths.

### Verification

- **Task 09 reproduction** — all three new request regressions failed on the unchanged Task 09 application, with 21 assertions, zero errors or skips. They exposed unmasked Nisab text, an unmasked share-value explanation and the missing empty-report history link.
- Request coverage checks monetary text across reports, anniversary and estimate years, payment totals, paid-so-far states and drawers; it also checks remembered dates, payment-only history, manual estimates, first use and user scoping.
- Browser coverage exercises Sure's actual privacy toggle, persistence across navigation and reload, computed blur styles and editable amount inputs. Desktop and phone flows cover chart-keyboard readouts, keyboard traversal into saved history, year switching, return to the empty report, horizontal overflow and retention of saved financial rows.
- **Focused Rails suite** — 227 tests and 7,783 assertions passed with zero failures, errors or skips. This includes the existing Tasks 01–09 regressions and the three new privacy/navigation request cases.
- **Zakat browser suite** — `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` passed with six tests and 180 assertions, zero failures, errors or skips. The two new cases exercise 1400-pixel desktop and 375-pixel phone viewports, actual privacy toggles, reload/navigation persistence, computed masking, editable fields, chart keyboard readouts, Tab/Enter year navigation, return navigation and saved-row retention. Neither viewport produced page-level horizontal overflow.
- **Lint and checkout** — RuboCop passed for five Ruby files, ERB lint passed for 17 templates, Biome lint passed for all 169 JavaScript files and `git diff --check` passed. All 22 changed application and test files matched the verified Linux checkout by SHA-256 after line-ending normalization.
- **Environment** — the verified Task 09 services, dependencies, existing test databases, loopback Redis and Selenium were reused sequentially. No new environment, migration, package installation or parallel test workload was needed. The stopped services retain the checkout and logs for Task 11.
- **Full Rails suite** — intentionally reserved for the end of Task 11, as requested. No full-suite run was started for Task 10.

### Trade-offs and remaining concerns

- Privacy retains Sure's visual masking behavior and immediate reveal, rather than introducing a separate Zakat redaction mechanism. Original figures remain available to the existing forms and chart data.
- Supporting notes can contain financial figures, so their displayed text and editing fields are masked as well. Action labels, dates and navigation remain readable.
- The empty report performs at most two scoped existence reads for saved history. It does not reconstruct historical years to decide whether to show a navigation link; Past Years remains responsible for its existing calculations and review states.
- The existing Task 11 date-save notice follow-up is unchanged.

## Task 11 · Product design and result clarity

**Status** — verified and closed on 14 December 2026.

**Implementation commit** — `b5cd6b078e682f2fe259ab0a9323bd1eb7be118e`, based on Task 10 closeout `d05f87370`.

### Product decisions

- The result now contains the essential dated calculation, using `DS::Table`: counted categories, eligible debts, eligible wealth and the amount or its unavailable/not-due explanation. The report and effective Hawl dates remain distinct. The existing disclosure retains individual inputs, provenance, full estimate explanations, methodology and assumptions.
- Missing-input instructions appear once, beside the result. The first actionable check is the primary action; the remaining fixes stay secondary. Other states have one primary next step using existing account, Hawl or Past Years flows. Completed-year links still open the effective anniversary without changing the saved report or confirmations. Hawl corrections remain available in the Hawl card.
- Estimate reasons are short summaries near the amount, with their full explanation in the existing disclosure. Loading distinguishes balance updates from dated-rate retrieval and does not imply a verified amount. A brief scope note clarifies included wealth and unsettled rulings without introducing new policy or features.

### Save-feedback investigation and architecture

- A deterministic browser regression reproduced the recorded symptom on Task 10: the date was saved and date-specific confirmations reset, but **Assessment date changed.** disappeared. The test holds the save response's redirect while an intervening report GET consumes the one-time session flash. It also queues a refresh while the drawer is open.
- Turbo saves now deliver feedback in their own response using `flash.now` and an update to a Zakat-only permanent status slot in the existing notification tray, followed by the existing redirect. A concurrent GET cannot steal that response-owned message. Subsequent refresh morphs retain the message until Sure's existing toast dismisses it.
- The slot is available to all controllers using `ZakatReportScoped`, including direct date-form visits. Only this transient slot is permanent; report figures and inputs continue to refresh normally. Other pages and plain HTML redirect/flash behavior retain their existing handling. No new notification store, JavaScript controller, timer, global refresh suppression or stylesheet is introduced.
- The summary reads existing evaluation results and formats them; it does not recalculate wealth, debts, FX, Nisab or Hawl. Snapshot isolation, conditional date reconciliation, payment cutoff, saved-history retention, privacy, query batching and rounding retain their Tasks 01–10 paths. No database or dependency changes are required.

### Verification

- **Reproduction and targeted fix** — the unmodified Task 10 browser case failed after verifying the saved date and cleared confirmation. The response-owned feedback version passed, including an intervening GET and a subsequent real Turbo refresh morph. Request coverage checks the response-owned message and absence of replayable flash.
- New request coverage exercises one primary action for due, estimated, below-Nisab, in-progress, incomplete and updating assessments. Existing dated-summary, privacy, correction and historical-navigation assertions retain their financial checks while following the revised presentation.
- Browser coverage retains complete account/property setup, privacy, saved-year navigation and confirmation journeys, and adds desktop/phone keyboard traversal of the result action and existing disclosure. Screenshots are captured from the verified Linux browser run for visual review.
- **Focused Rails suite** — 229 tests and 7,844 assertions passed with zero failures, errors or skips, including the Tasks 01–10 regressions.
- **Zakat browser suite** — eight tests and 217 assertions passed with zero failures, errors or skips. Coverage includes 1400-pixel desktop and 375-pixel phone layouts, keyboard activation of the primary action and disclosure, full setup/history/privacy journeys, and deterministic save-feedback concurrency. Visual review confirmed that the result and primary action precede the calculation and neither viewport has page-level horizontal overflow.
- **Lint and security** — RuboCop passed for four Ruby files, ERB lint passed for eight templates, and Biome passed for all 169 JavaScript files. Brakeman reported zero errors and zero security warnings; the eight existing ignored warnings remain unchanged.
- **Checkout and environment** — all 13 changed application, locale and test files, and all 71 cumulative application, configuration, schema and test files since `hackathon-baseline`, match the Linux checkout by SHA-256 after line-ending normalization. This comparison caught a stale Past Years template in the disposable checkout that rendered the feedback slot twice. The incomplete full run was stopped, the template restored from the repository and the affected browser suite rerun before restarting release verification. The verified disposable PostgreSQL, loopback Redis, Selenium, dependencies and existing databases are reused sequentially; no migrations or new environment setup were needed.
- **Full Rails suite** — `bin/rails test --seed 49029` passed with **20,485 tests, 130,201 assertions, zero failures, zero errors and nine skips** in 540.25 seconds. The run used six workers and the verified Linux checkout, with disposable PostgreSQL and loopback Redis. The skip count matches Task 09. `git diff --check` also passed.

### Trade-offs and remaining concerns

- The result remains a report-date calculation. Opening a completed year still evaluates that anniversary separately; its amount can differ with dated balances, debts or rates. The page explains the distinction instead of substituting an anniversary amount into the current report.
- Save feedback is transient and uses the existing toast lifetime. This change protects Zakat's Turbo save/redirect/refresh path without redesigning notification delivery elsewhere.
- The expanded calculation increases the result card's height, especially on a phone. Its state, amount and primary action precede the summary; detailed methodology stays collapsed.
- No new Zakat feature or financial ruling is added. Existing documented coverage limits and rate-recovery trade-offs continue to apply.

## Task 11 follow-up

### Intermittent Zakat date-save notice

**Status** — reproduced, fixed and verified in Task 11. The regression and complete Zakat browser suite pass, as does the final full Rails suite.

- After browsing Past Years and returning to the Zakat report, the browser test saved an earlier date through **Change date**. The report displayed the new date and asked for confirmations for that date. The assertion for **Assessment date changed.** failed on the first run. [Historical navigation browser test](../../test/system/zakat_report_test.rb#L387)
- The first run used `DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb --seed 49029` and finished with four tests, 104 assertions, one failure, and zero errors or skips. The isolated case at `test/system/zakat_report_test.rb:202` passed with 23 assertions. The full Zakat browser rerun passed with four tests and 108 assertions using the original expectations.
- The original failure did not capture its concurrent-request timing. Task 11 now reproduces the same symptom with an intervening GET that consumes the session flash, and verifies response-owned feedback through the redirect and a later refresh morph. Checks for the saved date and date-specific confirmations remain in place.

## Product and UX stage

**Status** — Tasks 09–11 verified and closed on 14 December 2026. This completes Tasks 01–11: Historical Data Integrity (01–05), Reliability and Architecture (06–08), and Product and UX (09–11).

**Final implementation** — `b5cd6b078e682f2fe259ab0a9323bd1eb7be118e`. This documentation closeout records its SHA; it changes no application or test code. Completed tests were not repeated for closeout. Publication is limited to `awshammad04/sure-zakat-improved` (`origin`); the team repository is not a push target.

### Completed work

| Task | Result carried forward | Implementation |
| --- | --- | --- |
| 01 | Historical balance proofs preserve unknown intervals, remembered years and payments. | `c4c60a5cf` |
| 02 | One dated FX resolver supplies report, chart and anniversary conversions with provenance. | `7f435e12a` |
| 03 | One Hawl cycle sequence and atomic corrections preserve associated payments, estimates and dates. | `63259d837` |
| 04 | Verified recorded amounts, including zero, take precedence without deleting saved estimates or payments. | `2edcf390c` |
| 05 | Completed-year navigation preserves the saved report and its date-specific confirmations. | `5aed147ee` |
| 06 | Shared rate scheduling, retained usable quotes, retry backoff and targeted refreshes recover failed fetches. | `dbcca5ede` |
| 07 | Repeatable Read snapshots and conditional reconciliation prevent mixed financial revisions and stale overwrites. | `ee1ffb3fd` |
| 08 | Batched historical evidence and shared debt, base and rounding calculations reduce query growth. | `1bb17832d` |
| 09 | Inclusive payment cutoff, debt-removal consequences and pre-debt chart semantics are explicit and consistent. | `f91176e14` |
| 10 | Sure's privacy behavior covers financial values and fields; empty reports retain access to their saved history. | `6e4bc4731` |
| 11 | Result hierarchy, one primary action, nearby calculation and concise uncertainty improve clarity; response-owned feedback fixes the concurrent date-save notice. | `b5cd6b078` |

### Final evidence and architecture

- The final implementation passed **229 focused tests / 7,844 assertions**, **eight browser tests / 217 assertions**, and the **full Rails suite: 20,485 tests / 130,201 assertions**, with zero failures or errors. The full suite has nine existing skips; focused and browser suites have none. Desktop, phone, keyboard, privacy, complete setup and historical navigation, and the deterministic save-feedback race are covered.
- RuboCop, ERB lint, Biome, Brakeman and `git diff --check` passed as recorded under Task 11. Brakeman has zero errors and security warnings, with eight existing ignored warnings. All 71 cumulative application, configuration, schema and test files since `hackathon-baseline` matched the tested Linux checkout. The 13 Task 11 application, locale and test files still matched that run's normalized SHA-256 manifest before the implementation commit.
- The verified disposable Linux services and existing databases were reused. Logs and screenshots remain locally under ignored `tmp/task11/`; the four audit services were stopped after verification. Closing this stage did not restart them or rerun completed checks.
- Financial policy, tenant boundaries, recorded data, dated FX provenance, uncertainty gaps, snapshot consistency, correction locks, estimate precedence and JOD rounding remain in place. Tasks 09–11 added no migration, dependency, new persisted model or design-system stylesheet. The only schema changes since the hackathon baseline are Tasks 01 and 03, with populated-upgrade preservation evidence above.
- The Task 08 benchmarks remain the performance evidence: batched reads reduce ten-account SQL calls substantially, while cumulative request time and snapshot duration did not improve against the hackathon baseline. Historical snapshots now cover more work. No fresh benchmark or broader performance claim is made for this closeout.

### Remaining concerns and handoff

- Historical values remain live evaluations of available evidence; missing balances or rates can leave an amount unavailable, and a better dated quote can refine an estimate. Remembered years retain the existing lookback bound. Rate recovery needs a visit after cooldown; separate assessments can still fetch the same public data concurrently.
- Payments settle years through today's inclusive cutoff. Manual debts have no settlement timeline, so removing one can increase earlier amounts. The chart describes pre-debt wealth for the Hawl rather than historical daily debt or Zakat due.
- Privacy retains Sure's visual masking contract, with values available to its existing forms and charts. The result card is taller on phones; its amount and primary action come first. Save feedback is transient and protected for the Zakat Turbo save path; notification delivery elsewhere is unchanged. The Task 11 follow-up is resolved, not an outstanding blocker.
- At the Tasks 01–11 closeout, JOD was the calculation and reporting currency, and saved payments and manual estimates used implicit JOD amounts. The [currency architecture handoff](CURRENCY_ARCHITECTURE_HANDOFF.md) records the original boundaries. [J02](#j02--persist-the-assessment-currency) records the current currency rules.

## J01 · Share dated FX observations with Sure

**Baseline** — Tasks 01–11 closeout at `a8c29a6d3`.

**Status** — Verified and closed on 14 December 2026.

**Implementation commit** — `6b66b4dd823b3073392bd58f2e0940420b9b0392`.

### Implementation decisions

- Native single-date lookups and series imports share provider observations with Zakat through [`ExchangeRate::Observation`](../../app/models/exchange_rate/observation.rb), using the existing quote table. Each row retains its provider or dataset, directed pair, requested date, observed date, retrieval time and decimal value. The single lookup binds that source key when it selects the adapter. Native import captures evidence before carrying rates forward or generating inverse rows. Native reporting still reads its existing `exchange_rates` projection and applies its usual lookup and balance-refresh rules.
- Providers supply an observation flag when their response establishes the pair and date. An echoed date, a provider-derived inverse or cross, and a native filled row supply no exact Zakat evidence. Older ambiguous single-date cache rows need verified replacement. Legacy series rows retain their estimated status. Manual overrides retain their precedence and six-day inclusive validity. PMA remains the first source for Zakat, including its dated gold prices. Assessment calculations, stored payments and estimates continue to use JOD.
- Zakat reads observations inside its existing snapshot and asks providers only in the background. It retains usable evidence through failed or older responses and keeps its own retry and series coverage policies. The rate job can also refresh an open page when a native lookup supplies a quote between enqueue and the worker's first read.

### Migration

[`20261214170000`](../../db/migrate/20261214170000_mark_observed_exchange_rate_quotes.rb) adds a non-null observation flag. It identifies eligible existing Frankfurter single-date evidence by provider key and dated, positive rate. The migration never infers provenance from `exchange_rates`.

On a disposable clone at schema version `20261212130000`, the migration preserved row counts and SHA-256 hashes for all pre-existing columns across **1,896 rows in 171 application tables**, plus four sequence states. The clone included modern and V1 assessments, Hawl corrections, two payments, three estimates, and both proven and ambiguous FX rows. Three Frankfurter singles received the flag. The other five cache rows kept their stored statuses and values. Rollback and reapplication reproduced the respective snapshots. Schema dumps from the same database runtime differed only by the new column and migration version.

After upgrade, Zakat still read the PMA quote with its prior observation date. The legacy Twelve Data single needed a verified replacement, and the native reporting lookup still returned its existing rate.

### Trade-offs

- An eligible single-date observation can be reused in either direction. Identical provider and pair series requests reuse a complete response for five minutes. A series response remains an estimate for Zakat, and native explicit refreshes bypass the shared response cache. Distinct windows and concurrent first misses can still fetch separately.
- Native fetching now records verified observations in addition to its reporting rows. An older native answer cannot replace newer Zakat evidence or start a Zakat retry cooldown. If only an unverified single or derived answer exists, Zakat needs a usable dated source or an applicable manual override. Gold still requires provider evidence.

### Measurements and verification

- Provider mocks counted **one provider call for two consumers** in each single-date direction and for a matching series window. A native explicit refresh made a second series call. The checks also verify that a native filled row and its inverse stay outside strict observation evidence and that a queued page refreshes when a native lookup supplies its missing quote.
- The focused Rails run passed **530 tests and 8,883 assertions**, with zero failures, errors or skips. It covers the Tasks 01–11 Zakat regressions, native lookup and importer behavior, mixed-currency views, provider metadata, and quote recovery. The first request-inclusive run needed a Tailwind build in the exported checkout.
- After binding the provider key to the selected adapter, the native FX and Zakat rate rerun passed **146 tests and 512 assertions** in a fresh database. On the reused database, one existing `EXPLAIN` assertion had selected a different index for the same query. J01 changes neither that query nor its indexes.
- The Zakat browser suite passed **8 tests and 217 assertions**, with zero failures, errors or skips. It retained coverage for setup, historical navigation, privacy and the concurrent date-save notice.
- RuboCop passed on 21 changed Ruby files. Brakeman reported zero errors and zero security warnings with eight existing ignored warnings. `git diff --check` passed.

The Task 08 fixture compared the parent and J01 with 1,801 days of history and five completed Hawl years. Both builds returned the same five obligations, 200.000 JOD per year with one account and 2,000.000 JOD with ten. Each row uses seven warm requests per revision. Counts exclude cached SQL and transaction control. Times are medians in milliseconds.

| Accounts | Path | SQL calls | Request time | Repeatable Read duration |
| ---: | --- | ---: | ---: | ---: |
| 1 | Report | 25 → 25 | 279.84 → 282.05 | 124.88 → 135.15 |
| 1 | Past Years | 26 → 26 | 257.78 → 274.17 | 115.62 → 143.51 |
| 10 | Report | 26 → 26 | 466.15 → 541.84 | 323.69 → 344.78 |
| 10 | Past Years | 27 → 27 | 501.69 → 465.99 | 323.69 → 324.17 |

Shared observations added no SQL queries to these warm requests. Timing varied between runs. The first J01 ten-account report median was 457.20 ms, and the repeat was 541.84 ms.

## J02 · Persist the assessment currency

**Baseline** — J01 at `6b66b4dd8` and the verified Tasks 01–11 closeout.

**Status** — Verified and closed on 14 December 2026.

### Implementation decisions

- A new assessment saves the family's primary currency when Sure recognizes it as a national currency and its precision fits the existing three-decimal amount columns. Otherwise it starts in JOD. The report and Past Years name the unsupported primary currency, explain the supported currency rule, and identify JOD as the fallback. An existing assessment reads its saved calculation currency. The legacy `currency` field retains the denomination of V1 inputs. Payments and estimates are recorded in the assessment currency with explicit currency tags. Manual metal prices retain their own unit. Debts retain their source currency, and FX overrides are scoped to their saved directed pair.
- Current and historical calculations use the same pair-aware dated resolver. They apply ownership and debt rules before comparing the unrounded eligible base with Nisab, then round the obligation once, half up, using Sure's currency precision. Hawl history and its accessible chart continue to show pre-debt wealth, with missing evidence carried as gaps.
- The gold source remains the dated XAU/JOD quote. When needed, a separate provider observation converts the price of gold to the assessment currency. Nisab retains both quotes and their dates. An applicable publication retains its original amount, currency, and source. The Palestinian 1447 publication remains a reference. Both Nisab paths use provider evidence, independent of any manual FX used for holdings or debts.
- If the family's supported preference differs from the assessment currency, the report and selected past year show a secondary equivalent of the obligation using the report date or anniversary. Its rate provenance or unavailable state is visible. The equivalent never enters Hawl timing, payment settlement, or estimate selection. A family preference change affects the secondary equivalent while the saved report, dates, amounts, and confirmations keep their original meaning.

### Migration and limits

[`20261214190000`](../../db/migrate/20261214190000_record_zakat_currencies.rb) adds assessment, payment, estimate, and manual-price currency fields. It adds a JOD target to already stored FX overrides and leaves all existing numeric data, dates, provenance and associations in place. Existing native debt currencies and legacy input currencies are untouched.

The populated PostgreSQL clone preserved hashes of the original values for **1,896 rows across 171 application tables** and all four sequence states. It included a V1 assessment, two payments, three estimates, an entered metal price, an FX override, and Hawl corrections. Schema dumps from the same runtime showed only the four new columns and migration version. Rollback and reapplication reproduced the JOD snapshots. Rollback refused a test assessment in USD, since the earlier schema could silently reinterpret its amounts.

The supported currency list reflects the storage precision available to this release. An available provider route is still required for dates that need conversion. If either gold leg is unavailable under the existing freshness rules, no Nisab is inferred from other dates, a manual rate, or a family reporting projection. Payment entry and settlement use one currency per assessment.

### Verification

- The combined Rails run passed **539 tests and 8,961 assertions**, with zero failures, errors or skips. It covers Zakat, native FX, provider behavior and Sure's mixed-currency reporting. A final currency and FX rerun passed **35 tests and 201 assertions** after making preferred equivalents lower priority than calculation quotes.
- The mixed USD fixture calculates **296.50 USD** from 12,000 USD of wealth and a 100 JOD debt at 1.40 USD per JOD. A manual JOD override changes the deduction while the gold-based threshold keeps the provider conversion. A later report uses its own dated threshold and the completed anniversary keeps its earlier calculation. Separate cases cover a missing gold conversion, a manual metal price stored in JOD, retry coverage for the same base in two targets, and half-up rounding in USD, JOD and JPY. The yen report renders whole-yen amounts and rejects a fractional yen payment.
- Request tests verify a newly persisted JPY assessment, a preserved JOD assessment after family preference changes, strict dated equivalents for the report and its anniversary, and the original JOD amount of a stored payment. Missing display FX leaves the JOD obligation available.
- The Zakat browser suite passed **8 tests and 217 assertions** with zero failures, errors or skips. RuboCop passed for the changed Ruby files, ERB lint passed for the changed templates, and Biome passed for both changed Stimulus controllers. Brakeman reported zero errors and zero security warnings, with eight existing ignored warnings.
- The closeout currency suite passed **10 tests and 90 assertions**, with zero failures, errors or skips. It checks the BTC fallback explanation on the first report visit and in Past Years, removal of the notice after changing to a supported primary currency, and preservation of an existing JPY assessment when the family switches to BTC. RuboCop and ERB lint passed for the closeout changes.

The Task 08 fixture compared J01 and J02 with the same JOD family preference. Each revision returned the same five completed obligations across 1,801 days. The one-account fixture returned 200.000 JOD per year, and the ten-account fixture returned 2,000.000 JOD. Each request path had seven warm samples per revision. Counts exclude cached SQL and transaction control. Times are medians in milliseconds.

| Accounts | Path | SQL calls | Request time | Repeatable Read duration |
| ---: | --- | ---: | ---: | ---: |
| 1 | Report | 25 → 24 | 304.16 → 303.43 | 140.19 → 129.66 |
| 1 | Past Years | 26 → 25 | 296.33 → 300.18 | 150.25 → 120.50 |
| 10 | Report | 26 → 25 | 574.87 → 573.76 | 418.47 → 404.31 |
| 10 | Past Years | 27 → 26 | 579.70 → 592.25 | 419.42 → 443.59 |

The same-currency fixture preserved query scaling. Requests for a preferred-currency equivalent or an additional FX pair add bounded quote reads. The benchmark does not measure those scenarios.

## Judges' currency architecture stage

**Status** — J01 and J02 verified and closed on 14 December 2026 in separate commits.

J01 shares verified, dated FX evidence with Sure. J02 persists the assessment currency, preserves the units of existing inputs and obligations, and explains the JOD fallback when the family primary currency is unsupported. The publication target is the independent repository, `awshammad04/sure-zakat-improved`.

The closeout used focused currency tests and lint. Comprehensive regression validation is reserved for Task 12.

## Task 12 · Final submission validation

**Status** — verified and closed on 15 December 2026. The security follow-up
was verified and closed separately at `b9c6da6f2`, with results recorded in
`a1be293b4`.

The 15 December 2026 validation pins the application to
`d134ed37dc60d62787e2de1bcba5089e3aa12e34` and the comparison to
`hackathon-baseline` (`b7c51fd7dd6c22d14e23396255c4c797e0a4eddc`).
The cumulative implementation covers Tasks 01–11 and J01–J02 across 25
commits and 101 changed files. Task 12 changes documentation in the tracked
checkout. Validation fixtures and raw logs are local under `tmp/task12/`.

### Environment and full Rails suite

The existing Linux audit containers supplied Ruby 3.4.13, PostgreSQL 18,
loopback Redis and Selenium Chromium. Each suite used a fresh disposable
database. The phases ran sequentially. The full Rails suite used six workers.
The first export introduced CRLF in unchanged provider snapshots, so that run
was stopped. Both replacements used `git -c core.autocrlf=false archive`.
Every archived file matched its Git blob and its executable flag.

`bin/rails test --seed 49029 --verbose` completed in 540.48 seconds with
**20,504 tests, 130,342 assertions, zero failures, zero errors and nine skips**.
The skips were in usage Redis, auto-sync, I18n and the general API tests.

### Focused financial and shared FX checks

The focused Rails run passed **540 tests and 8,974 assertions** in 129.79
seconds, with zero failures, errors or skips. It covered the report, Past
Years, demo data, native FX lookups and imports, the FX provider adapters
and mixed-currency reporting. The targeted cases exercised half-up rounding
in USD, JOD and JPY, rejection of fractional yen payments, protection of saved
denominations, dated equivalents, missing gold FX, and the precedence of a
verified zero over a saved estimate. PostgreSQL concurrency tests covered
financial snapshot consistency and a concurrent Hawl correction.

The original observation tests verified reuse in both consumer orders and
preservation of Sure's standard reporting projection. A separate PostgreSQL
race held the native and Zakat consumers after both saw the same empty cache.
Their two inserts converged on one row with the newer observed date and its
rate. The probe used the production observation store and two connections.

### Browser and accessibility checks

The Zakat, transaction FX, and mixed-currency goal browser suites passed
**15 tests and 239 assertions** in 86.98 seconds, with zero failures, errors
or skips. The Zakat flows covered keyboard access to the result action, rate
disclosure and historical year picker, chart arrow-key readouts, usable
masked inputs, privacy persistence, and return to the saved report. The
1400 px desktop and 375 px phone cases checked for horizontal overflow.
The date-save test exercised an intervening GET and a later Turbo refresh
morph. Screenshots of the result at both widths are in the local evidence.

### Cumulative populated upgrade

All four migrations applied in order to a database loaded and populated
from `hackathon-baseline`. Counts and SHA-256 hashes of the original data
matched for **1,898 rows across 171 tables**, including 24 populated tables.
All **four sequence states** matched. The comparison accounted for the four
new migration ledger entries, new columns and the JOD target added to
legacy overrides. On PostgreSQL 18.7, the migrated schema matched a fresh
load of the candidate schema. The rolled-back schema matched a fresh load
of the baseline. Rollback and reapplication reproduced their snapshots.

The upgraded application retained the V1 debt in USD, tagged the saved
payments, estimates and entered metal price with JOD, and preserved the
native FX projection. It read the legacy correction with both paid years
and moved the edited year's payment and estimate together. The migration
refused rollback after a test assessment held USD as its calculation
currency.

### Static checks

RuboCop inspected **3,819 files** with zero offenses. ERB Lint checked
**906 templates** with zero errors. Biome lint passed on **169 files**, and
both changed Stimulus controllers passed its format check.

Brakeman reported **zero errors and zero security warnings**, with eight
ignored warnings and one obsolete ignore entry. The importmap dependency
audit reported zero vulnerable packages.

The refreshed Ruby dependency audit exited 1. It found two high-severity
memory-exhaustion advisories in `websocket-driver` **0.9.1**, using
Ruby Advisory DB revision `d11a2222ee4190dd621fae93ebf79dbf1cacd049`.
At that revision, the lockfile was byte-identical to the baseline. The installed Action Cable
adapter leaves the legacy drafts option disabled, which is a precondition
for CVE-2026-144293. CVE-2026-144294 concerns handling after a server starts
closing a connection. Both advisories list **0.9.2** as the patched version.
At `d134ed37d`, the failed Ruby audit blocked release sign-off.
[CVE-2026-144293](https://github.com/advisories/GHSA-q3c8-h5pg-2836) ·
[CVE-2026-144294](https://github.com/advisories/GHSA-xr87-hm5c-qpwp)

### Baseline performance comparison

Both revisions returned five completed obligations across 1,801 days. The
one-account fixture returned 200.000 JOD per year and the ten-account cash
fixture returned 2,000.000 JOD. The mixed fixture used five JOD and five USD
accounts, a dated USD debt and a USD family preference, and returned
1,997.500 JOD per year. The candidate retained JOD as the calculation
currency in the mixed fixture and had cached rates for a USD equivalent.

The run order was baseline, candidate, candidate, baseline. Each run warmed
each path twice and measured seven requests per path on disposable databases.
All four runs passed 162 assertions each. The table reports medians from
14 requests per revision, fixture and path. SQL counts exclude cached
statements, schema reads and transaction control. Times are in milliseconds,
and snapshot time runs from PostgreSQL's Repeatable Read begin through commit.

| Fixture | Path | SQL calls | Request time | Snapshot time | SQL time |
|---|---|---:|---:|---:|---:|
| 1 cash account | Report | 66 → 54 | 230.81 → 262.63 | 64.79 → 94.54 | 28.07 → 25.31 |
| 1 cash account | Past Years | 49 → 55 | 218.11 → 264.51 | 69.89 → 100.82 | 22.68 → 23.76 |
| 10 cash accounts | Report | 121 → 55 | 392.77 → 431.84 | 248.08 → 293.50 | 49.37 → 26.47 |
| 10 cash accounts | Past Years | 122 → 56 | 378.48 → 446.09 | 239.59 → 307.83 | 47.16 → 25.64 |
| 10 mixed-currency accounts | Report | 139 → 65 | 445.10 → 553.59 | 252.13 → 367.96 | 54.78 → 30.87 |
| 10 mixed-currency accounts | Past Years | 130 → 68 | 410.09 → 518.23 | 243.06 → 352.38 | 48.71 → 30.89 |

Ten-account requests saved 62–74 SQL calls depending on the path and fixture.
Every median request took longer, and the request ranges overlapped in all six
cases. The historical snapshot includes anniversary, payment and estimate
reads that were outside the baseline snapshot. The mixed fixture includes
the preferred-currency read. These measurements use cached FX and cover
neither network fetch latency nor a live production workload.

### Submission readiness and remaining limits

The pinned implementation passed functional review. The inherited Ruby
dependency findings at that revision were resolved in the
[security follow-up](#websocket-dependency-security-follow-up).

Historical values are live assessments within a 1,830-day lookback. A gap
can leave the amount unavailable, a better quote can revise an estimate,
and retry depends on a later visit after cooldown. Manual debt removal can
change earlier deductions because manual debt has no dated settlement
history. Payments and estimates use one saved currency per assessment.
Privacy preserves Sure's visual masking behavior. The accessibility
evidence covers keyboard navigation, responsive layouts and the chart
readouts in Chromium.

The currency migration removes its temporary defaults after backfilling.
Coordinate it with the application upgrade so writers populate the new
required currency fields. After a non-JOD amount is recorded, the legacy
schema cannot safely represent its unit.

### WebSocket dependency security follow-up

**Status** — verified and closed on 15 December 2026.

Commit `b9c6da6f27d27d6e0f8b5d227c9d76552e341f24` on 15 December 2026
updates `websocket-driver` from 0.9.1 to **0.9.2**. Bundler's conservative
patch resolution changed one lockfile line. The installed Action Cable
version remains 8.1.4.1, and every other locked gem retained its version.

The install compiled the patched native extension under Ruby 3.4.13. The
Linux audit container needed a writable bundle because its shared gem
cache is read-only. The frozen bundle loaded `websocket-driver` 0.9.2,
and the archive used for regression testing matched every Git blob at the
patch commit.

`bundle exec bundler-audit check --update` exited 0 and reported
**no vulnerabilities found** against Ruby Advisory DB revision
`d11a2222ee4190dd621fae93ebf79dbf1cacd049`. The normal WebSocket transport
probe passed **one test with nine assertions**, covering negotiation,
two-way messages, ping/pong and a completed close handshake.

The Chromium Action Cable probe confirmed an active family subscription and
received a Turbo update through that WebSocket. It passed **one test with
two assertions**. Eight Zakat and four Trade Republic QR browser tests
passed with **234 assertions**. The focused Rails run covered the direct
Trade Republic client, session and controller paths, Turbo broadcasts,
Zakat currency and history, and shared FX. It passed **744 tests and
9,760 assertions**. All three runs finished with zero failures, errors or
skips.

The first full Rails run used a bundle linked to the shared cache. It
completed 20,504 tests and 130,340 assertions with three AI error-mapping
failures, zero errors and nine skips. The application identifies RubyLLM
errors by their backtrace path, which resolves differently through a
symlink. The same three tests reproduced the failures with linked gems
and passed with physical copies of the identical gem versions. The full
rerun used the physical bundle and a fresh PostgreSQL database.

The full rerun on `b9c6da6f2` used six workers and seed 49029. It passed
**20,504 tests and 130,343 assertions** in 517.72 seconds, with zero failures,
zero errors and the same nine skips as Task 12. The Ruby audit and regression
results close the two inherited findings. The security patch contains the
one lockfile change. Raw logs are under `tmp/task12-websocket/evidence/`.
