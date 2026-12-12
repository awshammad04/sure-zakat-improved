class RememberZakatHawlYearDates < ActiveRecord::Migration[8.1]
  def change
    add_column :zakat_assessments, :known_hawl_year_dates, :jsonb, default: {}, null: false
  end
end
