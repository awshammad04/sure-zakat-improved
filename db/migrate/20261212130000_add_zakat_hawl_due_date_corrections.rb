class AddZakatHawlDueDateCorrections < ActiveRecord::Migration[8.1]
  def change
    add_column :zakat_assessments, :hawl_due_date_corrections, :jsonb, default: {}, null: false
  end
end
