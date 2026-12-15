# Currency architecture handoff

Prepared on 14 December 2026 after closing Tasks 01–11 and the Product and UX stage. The verified implementation is `b5cd6b078e682f2fe259ab0a9323bd1eb7be118e`; [PROGRESS.md](PROGRESS.md#product-and-ux-stage) records the decisions, evidence and remaining concerns.

This document records the pre-currency-stage design. The implemented behavior
is recorded under [J01](PROGRESS.md#j01--share-dated-fx-observations-with-sure)
and [J02](PROGRESS.md#j02--persist-the-assessment-currency), with the cumulative
results under [Task 12](PROGRESS.md#task-12--final-submission-validation).

This is preparation for the judges' currency architecture feedback. Their specific comments have not been supplied here. Capture those comments and agree the intended behavior before choosing a design. No currency changes, new currency preference, migration or provider changes are included in this handoff.

## Current contract

- Eligible accounts, asset valuations and debts retain their source currencies. The calculation adjusts each source amount for ownership and eligibility, converts it with dated evidence to JOD, and sums without intermediate monetary rounding. The report, Hawl timeline and anniversaries share rate resolution; unknown evidence stays unavailable rather than becoming zero or rate one.
- `ZakatAssessment::REPORT_CURRENCY`, `Rates::TARGET` and `Policy::CURRENCY` each currently specify JOD. Policy compares the unrounded non-negative eligible base with Nisab and rounds Zakat once, half up, to JOD's three decimal places. These are calculation contracts, not just formatting labels.
- Nisab and gold valuation use dated JOD evidence. Nisab distinguishes a contextually applicable publication from a gold-based estimate; the current dated publication is reference material. Provider precedence, observation dates, provenance and estimate labels are part of the contract. [Currency methodology](../zakat/README.md#4-currencies-quotes-and-the-jod-conversion)
- Saved payments and manual past-year estimates have decimal amount columns with scale three and no per-row currency. Their current meaning is JOD. Payments remain separate from computed obligations and settle through today's inclusive cutoff. A currency preference change must not silently reinterpret these recorded numbers.
- The assessment's existing `currency` column can retain the original PS-CASH-V1 input currency, including the meaning of a legacy debt. It is not a ready-made V2 reporting-currency selector. Legacy upgrade preserves that debt's original currency. Source account and debt currencies also have meanings independent of any future display preference.

## Review map

| Boundary | Existing code and documentation | Review focus when feedback arrives |
| --- | --- | --- |
| Assessment and legacy inputs | [Assessment](../../app/models/zakat_assessment.rb), [legacy upgrade](../../app/models/zakat_assessment/legacy_upgrade.rb) | Separate original input currency from calculation and display choices; preserve legacy data. |
| Dated conversion and recovery | [Rates](../../app/models/zakat_assessment/rates.rb), [rate source](../../app/models/zakat_assessment/rate_source.rb), [quote cache](../../app/models/zakat_rate_quote.rb), [job](../../app/jobs/zakat_rates_job.rb) | Pair direction, provider capabilities, manual override meaning, cache identity, batching and retry behavior. |
| Threshold and arithmetic | [Nisab](../../app/models/zakat_assessment/nisab.rb), [Policy](../../app/models/zakat_assessment/policy.rb), [evaluation](../../app/models/zakat_assessment/evaluation.rb) | Consistent valuation date and unit, threshold comparison before rounding, minor-unit precision and estimate status. |
| Recorded settlement and estimates | [Payment](../../app/models/zakat_payment.rb), [manual estimate](../../app/models/zakat_past_year.rb), [schema](../../db/schema.rb) | Preserve original numbers, dates, bases and associations; define any conversion independently of the stored obligation estimate. |
| Presentation | [Helper](../../app/helpers/zakat_reports_helper.rb), [report views](../../app/views/zakat_reports), [methodology](../zakat/README.md) | Distinguish displayed currency from the unit used to determine Hawl, Nisab, due and remaining amounts; retain privacy and accessible labels. |

## Questions for the judges

1. What concrete problem should change: scattered JOD assumptions, optional display currency, a configurable calculation currency, payments recorded in another currency, or a combination? Record an example and expected result.
2. If a preference is intended, who owns it and what happens when it changes? Should previously recorded payments, estimates and historical calculations keep their original unit and meaning?
3. If display conversion is intended, which date values it: report date, anniversary or payment date? How should the page distinguish a converted display from the calculated obligation and its rounding?
4. If calculation currency is intended, how should dated Nisab publications, the gold estimate, Hawl crossings and minor-unit rounding work consistently? Changing valuation or rounding can change a result near a boundary.
5. Which currencies and provider paths must be supported, and what is the expected behavior when a dated quote or gold pair is unavailable? Which existing manual-rate meanings must remain compatible?

These are unresolved product and architecture questions, not an approved feature list. Prefer the smallest change that answers the actual feedback, reuse Sure's existing currency and money facilities, and justify any storage change with a concrete need to preserve recorded meaning.

## Preservation and future verification

Keep Tasks 01–11 as the regression baseline: verified balance revisions, dated ownership and interest, unknown transfer intervals, one FX resolver, original Hawl crossings and cycle corrections, atomic payment/estimate/year moves, verified-record precedence including zero, non-destructive navigation, retained rate evidence and retry backoff, one financial snapshot, conditional reconciliation, batched queries, inclusive payment cutoff, explicit debt semantics, privacy, keyboard navigation and response-owned save feedback.

Once scope is agreed, trace one mixed-currency report and its anniversary, threshold boundary, payment and saved manual estimate through the proposed change before implementation. Assess whether it changes storage, policy, presentation or several of those boundaries. Any required migration needs a populated-data preservation plan comparable to Tasks 01 and 03; existing implicit JOD rows must retain their meaning. Do not assume a migration is required.

Future regression coverage should follow the selected scope: source-equals-target identity, dated quote direction and missing/stale/estimated evidence, currencies with different minor units, threshold and rounding boundaries, report/anniversary parity, saved-row preservation across preference changes, legacy inputs, correction concurrency, query scaling, privacy and accessible amount labels. Reuse the verified Linux environment and avoid repeating completed tests until code changes or a concrete concern warrants validation.

The handoff baseline already passed 229 focused tests (7,844 assertions), eight browser tests (217 assertions), the full Rails suite (20,485 tests, 130,201 assertions, nine existing skips), lint and Brakeman. No failures or errors remain in those final runs. No tests were repeated to prepare this document.
