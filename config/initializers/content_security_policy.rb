# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.font_src    :self, :https, :data
    # :blob covers the client-side previews (photo/avatar previews read the
    # picked file via URL.createObjectURL), :data covers the signature canvas.
    policy.img_src     :self, :https, :data, :blob
    policy.object_src  :none
    policy.script_src  :self
    # unsafe_inline covers the style attributes Tailwind/Stimulus emit; the
    # Google Fonts stylesheet is imported from application.css.
    policy.style_src   :self, :unsafe_inline, "https://fonts.googleapis.com"
    # Active Storage direct uploads XHR straight to the bucket, and the app
    # autosaves to its own origin.
    policy.connect_src :self, "https://storage.googleapis.com"
    # ALTCHA's proof-of-work runs in a Web Worker built from a local blob.
    policy.worker_src  :self, :blob
    policy.frame_ancestors :none
    policy.base_uri    :self
    # Paying for a plan posts to our own controller, which redirects to Stripe's
    # hosted page. Browsers apply form-action to the URL the form *ends up* at, so
    # the checkout origin has to be named — it is the only one, and only for forms.
    policy.form_action :self, "https://checkout.stripe.com", "https://billing.stripe.com"
    # Specify URI for violation reports
    # policy.report_uri "/csp-violation-report-endpoint"
  end

  # Generate nonces for permitted inline scripts. A random per-request nonce is
  # used (rather than the session id) because the session is not always loaded
  # when the header is generated, which produced an empty `nonce-''` that the
  # browser then rejected.
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]

  # Report violations without enforcing the policy.
  # config.content_security_policy_report_only = true
end
