# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.2].define(version: 2027_01_02_110000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "queries", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "dnssec_failed"
    t.string "domain"
    t.integer "duration"
    t.uuid "query_group_id"
    t.json "results", default: "{}", null: false
    t.string "server"
    t.string "server_ip"
    t.string "session_id"
    t.string "type"
    t.datetime "updated_at", null: false
    t.index ["query_group_id"], name: "index_queries_on_query_group_id", where: "(query_group_id IS NOT NULL)"
    t.index ["session_id", "created_at"], name: "index_queries_on_session_id_and_created_at", order: { created_at: :desc }
  end

  create_table "query_groups", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "domain", null: false
    t.integer "duration"
    t.string "kind", null: false
    t.string "server"
    t.string "session_id"
    t.string "type"
    t.datetime "updated_at", null: false
    t.index ["session_id", "created_at"], name: "index_query_groups_on_session_id_and_created_at", order: { created_at: :desc }
  end

  add_foreign_key "queries", "query_groups"
end
