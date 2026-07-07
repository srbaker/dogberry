# frozen_string_literal: true

source "https://rubygems.org"

ruby file: ".ruby-version"

# libgit2 bindings for cloning package repos and reading tags/specs.
gem "rugged", "~> 1.7"

# Build automation (build / validate / serve tasks).
gem "rake", "~> 13.0"

# Local static server for `rake serve` (webrick left stdlib in Ruby 3.0).
gem "webrick", "~> 1.8"

group :test do
  gem "minitest", "~> 5.20"
end
