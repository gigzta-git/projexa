#!/usr/bin/env bash

# Exit on error
set -o errexit

echo "🚀 Starting Render Build Process..."

# 1. Install System Dependencies (Xvfb, etc.)
./bin/install-dependencies.sh

# 2. Provided Build Sequence
bundle install
bundle exec rake assets:precompile
bundle exec rake assets:clean
bundle exec rails db:migrate

echo "✅ Build Finished Successfully!"
