class AddProgressClaimToPaymentCertificates < ActiveRecord::Migration[8.1]
  def change
    add_reference :payment_certificates, :progress_claim, null: true,
                  foreign_key: { to_table: :progress_claims, on_delete: :nullify }
  end
end
