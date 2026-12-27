class CreateAlerts < ActiveRecord::Migration[8.1]
  def change
    # One row for each event. It is going on while ended_at is null.
    create_table :alerts do |t|
      t.references :server, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false # not_read or disk_full
      t.string :mount             # which disk
      t.datetime :started_at, null: false
      t.datetime :ended_at
    end
  end
end
