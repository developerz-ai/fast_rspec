# frozen_string_literal: true

ActiveRecord::Schema[7.2].define(version: 20_260_101_000_000) do
  create_table :posts, force: :cascade do |t|
    t.string :title, null: false
    t.timestamps
  end
end
