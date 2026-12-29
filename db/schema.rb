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

ActiveRecord::Schema[8.1].define(version: 2026_12_30_000000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activities", force: :cascade do |t|
    t.string "source_uid"
    t.string "name", null: false
    t.integer "outline_level", default: 1, null: false
    t.date "starts_on"
    t.date "finishes_on"
    t.integer "duration_days"
    t.integer "percent_complete", default: 0, null: false
    t.boolean "milestone", default: false, null: false
    t.boolean "summary", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_activities_on_cash_flow_id"
  end

  create_table "activity_links", force: :cascade do |t|
    t.bigint "trade_id", null: false
    t.bigint "activity_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "origin", default: "imported", null: false
    t.index ["activity_id"], name: "index_activity_links_on_activity_id"
    t.index ["origin"], name: "index_activity_links_on_origin"
    t.index ["trade_id", "activity_id"], name: "index_activity_links_on_trade_id_and_activity_id", unique: true
    t.index ["trade_id"], name: "index_activity_links_on_trade_id"
  end

  create_table "audit_events", force: :cascade do |t|
    t.string "auditable_type", null: false
    t.bigint "auditable_id", null: false
    t.bigint "user_id"
    t.string "kind", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["auditable_type", "auditable_id", "created_at"], name: "index_audit_events_on_auditable_and_created_at"
    t.index ["user_id"], name: "index_audit_events_on_user_id"
  end

  create_table "cash_flow_shares", force: :cascade do |t|
    t.bigint "cash_flow_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cash_flow_id", "user_id"], name: "index_cash_flow_shares_on_cash_flow_id_and_user_id", unique: true
    t.index ["cash_flow_id"], name: "index_cash_flow_shares_on_cash_flow_id"
    t.index ["user_id"], name: "index_cash_flow_shares_on_user_id"
  end

  create_table "cash_flows", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.string "name", null: false
    t.string "forecast_stance", default: "balanced", null: false
    t.decimal "contingency_pct", precision: 5, scale: 2, default: "2.5", null: false
    t.boolean "include_provisional_sums", default: true, null: false
    t.boolean "default", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "owner_id", null: false
    t.date "data_date"
    t.integer "working_days", default: [1, 2, 3, 4, 5], null: false, array: true
    t.datetime "programme_imported_at"
    t.jsonb "summary", default: {}, null: false
    t.datetime "summary_computed_at"
    t.index ["owner_id"], name: "index_cash_flows_on_owner_id"
    t.index ["project_id", "owner_id", "name"], name: "index_cash_flows_on_project_id_and_owner_id_and_name", unique: true
    t.index ["project_id", "owner_id"], name: "index_cash_flows_on_one_default_per_project_owner", unique: true, where: "\"default\""
    t.index ["project_id"], name: "index_cash_flows_on_project_id"
  end

  create_table "interests", force: :cascade do |t|
    t.string "name", null: false
    t.string "email", null: false
    t.string "organization"
    t.string "role"
    t.text "message"
    t.string "source", default: "landing", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_interests_on_created_at"
  end

  create_table "organizations", force: :cascade do |t|
    t.string "name", null: false
    t.string "time_zone", default: "Brisbane", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "currency", default: "AUD", null: false
    t.boolean "require_two_factor", default: false, null: false
    t.index "lower((name)::text)", name: "index_organizations_on_lower_name", unique: true
  end

  create_table "payment_certificate_lines", force: :cascade do |t|
    t.bigint "payment_certificate_id", null: false
    t.bigint "trade_id"
    t.string "code"
    t.string "description", null: false
    t.integer "position", default: 0, null: false
    t.decimal "percent_claimed", precision: 7, scale: 2
    t.bigint "contract_value_cents", default: 0, null: false
    t.bigint "claimed_to_date_cents", default: 0, null: false
    t.bigint "assessed_to_date_cents", default: 0, null: false
    t.bigint "previously_certified_cents", default: 0, null: false
    t.bigint "this_month_assessed_cents", default: 0, null: false
    t.bigint "difference_cents", default: 0, null: false
    t.string "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["payment_certificate_id"], name: "index_payment_certificate_lines_on_payment_certificate_id"
    t.index ["trade_id"], name: "index_payment_certificate_lines_on_trade_id"
  end

  create_table "payment_certificates", force: :cascade do |t|
    t.bigint "imported_by_id"
    t.integer "number", null: false
    t.string "source_filename"
    t.date "date_issued", null: false
    t.date "reference_date", null: false
    t.date "payment_due_on", null: false
    t.bigint "claimed_cents", default: 0, null: false
    t.bigint "assessed_cents", default: 0, null: false
    t.bigint "previously_certified_cents", default: 0, null: false
    t.bigint "assessed_to_date_cents", default: 0, null: false
    t.bigint "gst_cents", default: 0, null: false
    t.bigint "total_incl_gst_cents", default: 0, null: false
    t.bigint "retention_cents", default: 0, null: false
    t.bigint "contract_works_cents", default: 0, null: false
    t.bigint "variations_cents", default: 0, null: false
    t.bigint "contract_total_cents", default: 0, null: false
    t.bigint "original_contract_sum_cents"
    t.bigint "approved_variations_cents"
    t.bigint "adjusted_contract_sum_cents"
    t.jsonb "reasons", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "report", default: {}, null: false
    t.datetime "confirmed_at"
    t.bigint "cash_flow_id", null: false
    t.bigint "progress_claim_id"
    t.index ["cash_flow_id"], name: "index_payment_certificates_on_cash_flow_id"
    t.index ["imported_by_id"], name: "index_payment_certificates_on_imported_by_id"
    t.index ["progress_claim_id"], name: "index_payment_certificates_on_progress_claim_id"
  end

  create_table "progress_claim_lines", force: :cascade do |t|
    t.bigint "progress_claim_id", null: false
    t.bigint "trade_id"
    t.string "section"
    t.string "code"
    t.string "description", null: false
    t.integer "position", default: 0, null: false
    t.decimal "percent_claimed", precision: 7, scale: 2
    t.bigint "contract_sum_cents", default: 0, null: false
    t.bigint "claimed_to_date_cents", default: 0, null: false
    t.bigint "previously_approved_cents", default: 0, null: false
    t.bigint "this_month_claim_cents", default: 0, null: false
    t.string "comments"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["progress_claim_id", "position"], name: "index_progress_claim_lines_on_claim_and_position"
    t.index ["progress_claim_id"], name: "index_progress_claim_lines_on_progress_claim_id"
    t.index ["trade_id"], name: "index_progress_claim_lines_on_trade_id"
  end

  create_table "progress_claims", force: :cascade do |t|
    t.bigint "imported_by_id"
    t.bigint "certified_by_certificate_id"
    t.integer "number", null: false
    t.string "source_filename"
    t.date "reference_date", null: false
    t.date "payment_due_on"
    t.bigint "contract_works_cents", default: 0, null: false
    t.bigint "variations_cents", default: 0, null: false
    t.bigint "contract_total_cents", default: 0, null: false
    t.bigint "claimed_to_date_cents", default: 0, null: false
    t.bigint "previously_approved_cents", default: 0, null: false
    t.bigint "this_month_claim_cents", default: 0, null: false
    t.datetime "confirmed_at"
    t.datetime "certified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.string "origin", default: "imported", null: false
    t.datetime "issued_at"
    t.index ["cash_flow_id"], name: "index_progress_claims_on_cash_flow_id"
    t.index ["certified_by_certificate_id"], name: "index_progress_claims_on_certified_by_certificate_id"
    t.index ["imported_by_id"], name: "index_progress_claims_on_imported_by_id"
    t.index ["origin"], name: "index_progress_claims_on_origin"
  end

  create_table "project_delays", force: :cascade do |t|
    t.string "kind", default: "weather", null: false
    t.string "label"
    t.date "starts_on", null: false
    t.date "finishes_on", null: false
    t.decimal "days_lost", precision: 6, scale: 2, default: "0.0", null: false
    t.string "scope", default: "project", null: false
    t.bigint "trade_discipline_id"
    t.string "method", default: "stretch", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "trade_id"
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_project_delays_on_cash_flow_id"
    t.index ["kind"], name: "index_project_delays_on_kind"
    t.index ["trade_discipline_id"], name: "index_project_delays_on_trade_discipline_id"
    t.index ["trade_id"], name: "index_project_delays_on_trade_id"
    t.check_constraint "days_lost >= 0::numeric", name: "project_delays_days_lost_positive"
  end

  create_table "project_holidays", force: :cascade do |t|
    t.date "occurs_on", null: false
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_project_holidays_on_cash_flow_id"
  end

  create_table "project_imports", force: :cascade do |t|
    t.bigint "imported_by_id"
    t.string "workbook_filename"
    t.string "programme_filename"
    t.integer "trades", default: 0, null: false
    t.integer "activities", default: 0, null: false
    t.integer "dated_trades", default: 0, null: false
    t.integer "total_trades", default: 0, null: false
    t.integer "unlinked_activities", default: 0, null: false
    t.jsonb "unmatched_trades", default: [], null: false
    t.bigint "total_cents"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_project_imports_on_cash_flow_id"
    t.index ["imported_by_id"], name: "index_project_imports_on_imported_by_id"
  end

  create_table "project_memberships", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "user_id"], name: "index_project_memberships_on_project_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_project_memberships_on_user_id"
  end

  create_table "project_periods", force: :cascade do |t|
    t.date "starts_on", null: false
    t.string "label"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_project_periods_on_cash_flow_id"
  end

  create_table "project_variations", force: :cascade do |t|
    t.string "description", null: false
    t.bigint "amount_cents", null: false
    t.date "starts_on", null: false
    t.date "finishes_on", null: false
    t.string "effect", default: "extend_pc", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_project_variations_on_cash_flow_id"
  end

  create_table "projects", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "currency", default: "AUD", null: false
    t.date "data_date"
    t.integer "working_days", default: [1, 2, 3, 4, 5], null: false, array: true
    t.string "client_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "programme_imported_at"
    t.jsonb "summary", default: {}, null: false
    t.datetime "summary_computed_at"
    t.index ["organization_id", "name"], name: "index_projects_on_organization_id_and_name", unique: true
    t.index ["organization_id"], name: "index_projects_on_organization_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "user_agent"
    t.string "ip_address"
    t.datetime "last_seen_at"
    t.datetime "expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_sessions_on_expires_at"
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "solid_cable_messages", force: :cascade do |t|
    t.binary "channel", null: false
    t.binary "payload", null: false
    t.bigint "channel_hash", null: false
    t.datetime "created_at", null: false
    t.index ["channel"], name: "index_solid_cable_messages_on_channel"
    t.index ["channel_hash"], name: "index_solid_cable_messages_on_channel_hash"
    t.index ["created_at"], name: "index_solid_cable_messages_on_created_at"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.integer "byte_size", null: false
    t.bigint "key_hash", null: false
    t.datetime "created_at", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.string "concurrency_key"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.text "description"
    t.boolean "static", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "trade_activities", force: :cascade do |t|
    t.bigint "trade_id", null: false
    t.string "name", null: false
    t.bigint "amount_cents", default: 0, null: false
    t.date "starts_on"
    t.date "finishes_on"
    t.string "spread", default: "even", null: false
    t.date "occurs_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["trade_id"], name: "index_trade_activities_on_trade_id"
  end

  create_table "trade_costs", force: :cascade do |t|
    t.bigint "trade_id", null: false
    t.string "basis", default: "monthly", null: false
    t.bigint "project_period_id"
    t.date "occurs_on"
    t.bigint "amount_cents", default: 0, null: false
    t.string "note"
    t.string "origin", default: "client", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_period_id"], name: "index_trade_costs_on_project_period_id"
    t.index ["trade_id", "project_period_id"], name: "index_trade_costs_monthly_unique", unique: true, where: "((basis)::text = 'monthly'::text)"
    t.index ["trade_id"], name: "index_trade_costs_on_trade_id"
    t.check_constraint "basis::text = 'monthly'::text AND project_period_id IS NOT NULL AND occurs_on IS NULL OR basis::text = 'project_total'::text AND project_period_id IS NULL AND occurs_on IS NOT NULL", name: "trade_costs_basis_shape"
  end

  create_table "trade_disciplines", force: :cascade do |t|
    t.string "section", default: "construction", null: false
    t.string "name", null: false
    t.string "code"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "cash_flow_id", null: false
    t.index ["cash_flow_id"], name: "index_trade_disciplines_on_cash_flow_id"
  end

  create_table "trades", force: :cascade do |t|
    t.bigint "trade_discipline_id", null: false
    t.string "name", null: false
    t.string "code"
    t.integer "position", default: 0, null: false
    t.date "starts_on"
    t.date "finishes_on"
    t.string "origin", default: "client", null: false
    t.string "source_ref"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "activity_pattern"
    t.string "spread"
    t.bigint "budget_cents"
    t.date "occurs_on"
    t.index ["trade_discipline_id", "code"], name: "index_trades_on_trade_discipline_id_and_code", unique: true
    t.index ["trade_discipline_id", "position"], name: "index_trades_on_trade_discipline_id_and_position"
    t.index ["trade_discipline_id"], name: "index_trades_on_trade_discipline_id"
  end

  create_table "users", force: :cascade do |t|
    t.bigint "organization_id"
    t.string "email"
    t.string "username"
    t.string "password_digest"
    t.integer "role", default: 3, null: false
    t.datetime "invited_at"
    t.datetime "email_verification_required_at"
    t.datetime "email_verified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "last_project_id"
    t.text "two_factor_secret_ciphertext"
    t.datetime "two_factor_enabled_at"
    t.datetime "two_factor_last_used_at"
    t.text "two_factor_recovery_codes_ciphertext"
    t.index ["created_at"], name: "index_users_on_created_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["invited_at"], name: "index_users_on_invited_at"
    t.index ["last_project_id"], name: "index_users_on_last_project_id"
    t.index ["organization_id", "role"], name: "index_users_on_organization_id_and_role"
    t.index ["organization_id"], name: "index_users_on_organization_id"
    t.index ["username"], name: "index_users_on_username", unique: true
  end

  create_table "variation_activities", force: :cascade do |t|
    t.bigint "project_variation_id", null: false
    t.string "name", null: false
    t.bigint "amount_cents", default: 0, null: false
    t.date "starts_on", null: false
    t.date "finishes_on", null: false
    t.string "spread", default: "even", null: false
    t.date "occurs_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_variation_id"], name: "index_variation_activities_on_project_variation_id"
  end

  add_foreign_key "activities", "cash_flows", on_delete: :cascade
  add_foreign_key "activity_links", "activities", on_delete: :cascade
  add_foreign_key "activity_links", "trades", on_delete: :cascade
  add_foreign_key "cash_flow_shares", "cash_flows"
  add_foreign_key "cash_flow_shares", "users"
  add_foreign_key "cash_flows", "projects"
  add_foreign_key "cash_flows", "users", column: "owner_id"
  add_foreign_key "payment_certificate_lines", "payment_certificates", on_delete: :cascade
  add_foreign_key "payment_certificate_lines", "trades", on_delete: :nullify
  add_foreign_key "payment_certificates", "cash_flows", on_delete: :cascade
  add_foreign_key "payment_certificates", "progress_claims", on_delete: :nullify
  add_foreign_key "payment_certificates", "users", column: "imported_by_id", on_delete: :nullify
  add_foreign_key "progress_claims", "cash_flows", on_delete: :cascade
  add_foreign_key "project_delays", "cash_flows", on_delete: :cascade
  add_foreign_key "project_delays", "trade_disciplines", on_delete: :cascade
  add_foreign_key "project_delays", "trades", on_delete: :cascade
  add_foreign_key "project_holidays", "cash_flows", on_delete: :cascade
  add_foreign_key "project_imports", "cash_flows", on_delete: :cascade
  add_foreign_key "project_imports", "users", column: "imported_by_id"
  add_foreign_key "project_memberships", "projects", on_delete: :cascade
  add_foreign_key "project_memberships", "users", on_delete: :cascade
  add_foreign_key "project_periods", "cash_flows", on_delete: :cascade
  add_foreign_key "project_variations", "cash_flows", on_delete: :cascade
  add_foreign_key "projects", "organizations"
  add_foreign_key "trade_activities", "trades", on_delete: :cascade
  add_foreign_key "trade_costs", "project_periods", on_delete: :cascade
  add_foreign_key "trade_costs", "trades", on_delete: :cascade
  add_foreign_key "trade_disciplines", "cash_flows", on_delete: :cascade
  add_foreign_key "trades", "trade_disciplines", on_delete: :cascade
  add_foreign_key "users", "projects", column: "last_project_id", on_delete: :nullify
  add_foreign_key "variation_activities", "project_variations", on_delete: :cascade
end
