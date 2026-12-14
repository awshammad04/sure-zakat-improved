class MarkObservedExchangeRateQuotes < ActiveRecord::Migration[8.1]
  def up
    add_column :zakat_rate_quotes, :observed, :boolean, default: false, null: false

    # Frankfurter singles already stored the provider's observation date. Other
    # legacy singles may contain an echoed request date or an inverted rate.
    execute <<~SQL
      UPDATE zakat_rate_quotes SET observed = TRUE
      WHERE provider IN ('frankfurter', 'frankfurter:PMA') AND status = 'ok'
        AND quoted_on <= requested_on AND rate > 0 AND rate::text <> 'Infinity'
    SQL
  end

  def down
    remove_column :zakat_rate_quotes, :observed
  end
end
