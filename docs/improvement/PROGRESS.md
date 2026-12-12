# Foothill Sidequest individual improvement progress

The independent workspace starts at `hackathon-baseline` (`b7c51fd7dd6c22d14e23396255c4c797e0a4eddc`) from the team’s `feature/zakat` branch. Update this log after every subsequent task with the implementation commit, verification, trade-offs, and open dependencies.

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
- **Task 03 must integrate with the new Hawl year persistence mechanism.** Use `known_hawl_year_dates` and the existing year-move behavior when changing completion dates or year identity. Verify that remembered dates, payments, and manual estimates stay associated through corrections, temporary gaps, and recovery.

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

## Next tasks

- **Task 03** — pending. Integrate with the Hawl year persistence established in Task 01.
