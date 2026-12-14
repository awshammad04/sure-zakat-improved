class RecordZakatCurrencies < ActiveRecord::Migration[8.1]
  def up
    add_column :zakat_assessments, :calculation_currency, :string, null: false, default: "JOD"
    add_column :zakat_payments, :currency, :string, null: false, default: "JOD"
    add_column :zakat_past_years, :currency, :string, null: false, default: "JOD"
    add_column :zakat_account_choices, :metal_price_currency, :string

    execute "UPDATE zakat_account_choices SET metal_price_currency = 'JOD' WHERE metal_price_per_gram IS NOT NULL"
    execute <<~SQL
      UPDATE zakat_assessments SET rate_overrides = (
        SELECT jsonb_object_agg(key, value || '{"quote":"JOD"}'::jsonb)
        FROM jsonb_each(rate_overrides)
      ) WHERE rate_overrides <> '{}'::jsonb
    SQL

    change_column_default :zakat_assessments, :calculation_currency, from: "JOD", to: nil
    change_column_default :zakat_payments, :currency, from: "JOD", to: nil
    change_column_default :zakat_past_years, :currency, from: "JOD", to: nil
  end

  def down
    if select_value(<<~SQL)
      SELECT EXISTS (
        SELECT 1 FROM zakat_assessments WHERE calculation_currency <> 'JOD'
        UNION ALL SELECT 1 FROM zakat_payments WHERE currency <> 'JOD'
        UNION ALL SELECT 1 FROM zakat_past_years WHERE currency <> 'JOD'
        UNION ALL SELECT 1 FROM zakat_account_choices WHERE metal_price_currency <> 'JOD'
        UNION ALL SELECT 1 FROM zakat_assessments, jsonb_each(rate_overrides) AS entry
          WHERE entry.value->>'quote' <> 'JOD'
      )
    SQL
      raise ActiveRecord::IrreversibleMigration, "Zakat already contains amounts or inputs in currencies other than JOD"
    end

    execute <<~SQL
      UPDATE zakat_assessments SET rate_overrides = (
        SELECT jsonb_object_agg(key, value - 'quote') FROM jsonb_each(rate_overrides)
      ) WHERE rate_overrides <> '{}'::jsonb
    SQL
    remove_column :zakat_account_choices, :metal_price_currency
    remove_column :zakat_past_years, :currency
    remove_column :zakat_payments, :currency
    remove_column :zakat_assessments, :calculation_currency
  end
end
