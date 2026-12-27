class CreateServersAndReadings < ActiveRecord::Migration[8.1]
  def change
    create_table :servers do |t|
      t.references :account, null: false, foreign_key: true, index: false
      t.string :name, null: false
      t.string :url, null: false
      t.text :token, null: false # encrypted
      t.text :certificate
      t.jsonb :info, null: false, default: {}

      t.datetime :last_read_at     # the last time it worked
      t.string :problem            # why it does not work now, or null
      t.integer :failed_reads, null: false, default: 0 # in a row

      t.timestamps
      t.index [ :account_id, :url ], unique: true
    end

    # One row a minute for each server.
    create_table :readings do |t|
      t.references :server, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.datetime :read_at, null: false # by our clock: the server's own may be wrong
      t.jsonb :snapshot, null: false
      t.index [ :server_id, :read_at ]
    end
  end
end
