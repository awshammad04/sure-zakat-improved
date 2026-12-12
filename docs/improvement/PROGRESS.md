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

## Next tasks

- **Task 02** — pending.
- **Task 03** — pending. Integrate with the Hawl year persistence established in Task 01.
