# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin_all_from "app/javascript/utils", under: "utils"
# This is the line that must be present and correct:
pin "@rails/activestorage", to: "activestorage.esm.js"
pin "custom_confirm", to: "custom_confirm.js"
pin "@rails/actioncable", to: "actioncable.esm.js"

# Charting: Chartkick with the Chart.js bundle it ships, served locally (CSP self).
pin "chartkick", to: "chartkick.js"
pin "Chart.bundle", to: "Chart.bundle.js"
# ALTCHA proof-of-work widget for the public interest form.
pin "altcha", to: "altcha.js"
