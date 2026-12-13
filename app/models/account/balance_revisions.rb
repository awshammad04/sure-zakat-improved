# Proves whether an account's stored balances cover every write that can
# change them.
#
# Each balance-affecting write bumps `balance_inputs_revision` on the account
# row inside the write's own transaction. Balance::Materializer reads that
# counter after taking the same row's lock (so a concurrent write either
# committed before the read or waits for the materialization to commit) and
# stores it as `balances_materialized_revision` in the transaction that
# persists the balances. Equal counters therefore mean the stored balances
# reflect every committed write, including deletions, which leave no row to
# timestamp.
module Account::BalanceRevisions
  extend ActiveSupport::Concern

  class_methods do
    # Bumps in id order, one statement per account, so two writers touching
    # the same pair of accounts take the row locks in the same order.
    def bump_balance_inputs_revision!(account_ids)
      Array(account_ids).compact.uniq.sort.each do |account_id|
        where(id: account_id).update_all("balance_inputs_revision = balance_inputs_revision + 1")
      end
    end
  end

  # Use loaded revisions only for accounts read in the same snapshot as
  # their balances. Other callers need a fresh read after concurrent writes.
  def balances_cover_inputs?(use_loaded_revisions: false)
    inputs, materialized = if use_loaded_revisions
      [ balance_inputs_revision, balances_materialized_revision ]
    else
      self.class.where(id: id).pick(:balance_inputs_revision, :balances_materialized_revision)
    end
    inputs.present? && materialized.to_i >= inputs.to_i
  end

  # A sync that folded into a running one (Syncable#sync_later reuses it and
  # cannot widen a window that already started) may have finished without the
  # write. Ask for one more sync; it reads the current counter, so this stops
  # once the balances cover the inputs. Only after a completed sync: a failed
  # materialization would fail again and queue forever.
  def resync_if_balance_inputs_uncovered
    latest = syncs.ordered.first
    return unless latest&.completed?
    return if balances_cover_inputs?

    sync_later
  end
end
