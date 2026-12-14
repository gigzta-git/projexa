// Colours live in @theme (app/assets/tailwind/application.css) — the single
// place to retune the palette. This file only carries what @theme does not.
module.exports = {
    content: [
        './app/views/**/*.html.erb',
        './app/helpers/**/*.rb',
        './app/assets/stylesheets/**/*.css',
        './app/javascript/**/*.js'
    ],
    theme: {
        extend: {
            fontFamily: {
                serif: ['"DM Serif Display"', 'serif'],
            }
        }
    },
    plugins: [
        // require('@tailwindcss/forms'),
    ]
}
