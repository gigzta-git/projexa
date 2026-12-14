# The whole Projexa schema, in one migration: an organization owns its people, a
# person signs in with a session, and administrators' changes leave an audit trail.
# The infrastructure tables (Active Storage, Solid Cache/Queue/Cable) come with it so
# a fresh database is one `bin/rails db:migrate` away.
class CreateProjexaSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :organizations do |t|
      t.string :name, null: false
      t.string :time_zone, null: false, default: "Brisbane"
      t.timestamps
    end
    add_index :organizations, "lower(name)", unique: true, name: "index_organizations_on_lower_name"

    create_table :users do |t|
      t.references :organization, index: true
      t.string :email
      t.string :username
      t.string :password_digest
      # admin: 1, super_admin: 2, member: 3
      t.integer :role, null: false, default: 3

      # Invitation: set until the invited person chooses a password.
      t.datetime :invited_at
      # Email verification: set when a self-serve sign-up must prove its address.
      t.datetime :email_verification_required_at
      t.datetime :email_verified_at

      t.timestamps
    end
    add_index :users, :email, unique: true
    add_index :users, :username, unique: true
    add_index :users, :created_at
    add_index :users, :invited_at
    add_index :users, [ :organization_id, :role ]

    create_table :sessions do |t|
      t.references :user, null: false, index: true
      t.string :user_agent
      t.string :ip_address
      t.datetime :last_seen_at
      t.datetime :expires_at
      t.timestamps
    end
    add_index :sessions, :expires_at

    create_table :audit_events do |t|
      t.string :auditable_type, null: false
      t.bigint :auditable_id, null: false
      t.references :user, index: true
      t.string :kind, null: false
      t.jsonb :metadata, null: false, default: {}
      t.datetime :created_at, null: false
    end
    add_index :audit_events, [ :auditable_type, :auditable_id, :created_at ],
              name: "index_audit_events_on_auditable_and_created_at"

    create_active_storage_tables
    create_solid_cache_tables
    create_solid_queue_tables
    create_solid_cable_tables
  end

  private

  def create_active_storage_tables
    create_table :active_storage_blobs do |t|
      t.string :key, null: false
      t.string :filename, null: false
      t.string :content_type
      t.text :metadata
      t.string :service_name, null: false
      t.bigint :byte_size, null: false
      t.string :checksum
      t.datetime :created_at, null: false
    end
    add_index :active_storage_blobs, :key, unique: true

    create_table :active_storage_attachments do |t|
      t.string :name, null: false
      t.string :record_type, null: false
      t.bigint :record_id, null: false
      t.bigint :blob_id, null: false
      t.datetime :created_at, null: false
    end
    add_index :active_storage_attachments, :blob_id
    add_index :active_storage_attachments, [ :record_type, :record_id, :name, :blob_id ],
              unique: true, name: "index_active_storage_attachments_uniqueness"

    create_table :active_storage_variant_records do |t|
      t.bigint :blob_id, null: false
      t.string :variation_digest, null: false
    end
    add_index :active_storage_variant_records, [ :blob_id, :variation_digest ],
              unique: true, name: "index_active_storage_variant_records_uniqueness"
  end

  def create_solid_cache_tables
    create_table :solid_cache_entries do |t|
      t.binary :key, null: false
      t.binary :value, null: false
      t.integer :byte_size, null: false
      t.bigint :key_hash, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_cache_entries, :byte_size
    add_index :solid_cache_entries, :key_hash, unique: true
    add_index :solid_cache_entries, [ :key_hash, :byte_size ]
  end

  def create_solid_queue_tables
    create_table :solid_queue_jobs do |t|
      t.string :queue_name, null: false
      t.string :class_name, null: false
      t.text :arguments
      t.integer :priority, null: false, default: 0
      t.string :active_job_id
      t.string :concurrency_key
      t.datetime :scheduled_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :solid_queue_jobs, :active_job_id
    add_index :solid_queue_jobs, :class_name
    add_index :solid_queue_jobs, :finished_at
    add_index :solid_queue_jobs, [ :queue_name, :finished_at ], name: "index_solid_queue_jobs_for_filtering"
    add_index :solid_queue_jobs, [ :scheduled_at, :finished_at ], name: "index_solid_queue_jobs_for_alerting"

    create_table :solid_queue_blocked_executions do |t|
      t.bigint :job_id, null: false
      t.string :queue_name, null: false
      t.integer :priority, null: false, default: 0
      t.string :concurrency_key, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_blocked_executions, :job_id, unique: true
    add_index :solid_queue_blocked_executions, [ :expires_at, :concurrency_key ],
              name: "index_solid_queue_blocked_executions_for_maintenance"
    add_index :solid_queue_blocked_executions, [ :concurrency_key, :priority, :job_id ],
              name: "index_solid_queue_blocked_executions_for_release"

    create_table :solid_queue_claimed_executions do |t|
      t.bigint :job_id, null: false
      t.bigint :process_id
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_claimed_executions, :job_id, unique: true
    add_index :solid_queue_claimed_executions, [ :process_id, :job_id ]

    create_table :solid_queue_failed_executions do |t|
      t.bigint :job_id, null: false
      t.text :error
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_failed_executions, :job_id, unique: true

    create_table :solid_queue_ready_executions do |t|
      t.bigint :job_id, null: false
      t.string :queue_name, null: false
      t.integer :priority, null: false, default: 0
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_ready_executions, :job_id, unique: true
    add_index :solid_queue_ready_executions, [ :priority, :job_id ], name: "index_solid_queue_poll_all"
    add_index :solid_queue_ready_executions, [ :queue_name, :priority, :job_id ], name: "index_solid_queue_poll_by_queue"

    create_table :solid_queue_scheduled_executions do |t|
      t.bigint :job_id, null: false
      t.string :queue_name, null: false
      t.integer :priority, null: false, default: 0
      t.datetime :scheduled_at, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_scheduled_executions, :job_id, unique: true
    add_index :solid_queue_scheduled_executions, [ :scheduled_at, :priority, :job_id ],
              name: "index_solid_queue_dispatch_all"

    create_table :solid_queue_recurring_tasks do |t|
      t.string :key, null: false
      t.string :schedule, null: false
      t.string :command, limit: 2048
      t.string :class_name
      t.text :arguments
      t.string :queue_name
      t.integer :priority, default: 0
      t.text :description
      t.boolean :static, null: false, default: true
      t.timestamps
    end
    add_index :solid_queue_recurring_tasks, :key, unique: true
    add_index :solid_queue_recurring_tasks, :static

    create_table :solid_queue_recurring_executions do |t|
      t.bigint :job_id, null: false
      t.string :task_key, null: false
      t.datetime :run_at, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_recurring_executions, :job_id, unique: true
    add_index :solid_queue_recurring_executions, [ :task_key, :run_at ], unique: true

    create_table :solid_queue_processes do |t|
      t.string :kind, null: false
      t.datetime :last_heartbeat_at, null: false
      t.bigint :supervisor_id
      t.integer :pid, null: false
      t.string :hostname
      t.text :metadata
      t.datetime :created_at, null: false
      t.string :name, null: false
    end
    add_index :solid_queue_processes, :last_heartbeat_at
    add_index :solid_queue_processes, [ :name, :supervisor_id ], unique: true
    add_index :solid_queue_processes, :supervisor_id

    create_table :solid_queue_pauses do |t|
      t.string :queue_name, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_queue_pauses, :queue_name, unique: true

    create_table :solid_queue_semaphores do |t|
      t.string :key, null: false
      t.integer :value, null: false, default: 1
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :solid_queue_semaphores, :expires_at
    add_index :solid_queue_semaphores, :key, unique: true
    add_index :solid_queue_semaphores, [ :key, :value ]
  end

  def create_solid_cable_tables
    create_table :solid_cable_messages do |t|
      t.binary :channel, null: false
      t.binary :payload, null: false
      t.bigint :channel_hash, null: false
      t.datetime :created_at, null: false
    end
    add_index :solid_cable_messages, :channel
    add_index :solid_cable_messages, :channel_hash
    add_index :solid_cable_messages, :created_at
  end
end
