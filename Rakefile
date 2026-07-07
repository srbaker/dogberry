# frozen_string_literal: true

DOCS = "docs"

desc "Rebuild docs/ from packages.ston"
task :build do
  ruby "bin/build"
end

desc "Validate packages.ston (pass no_reachable=1 to skip network checks)"
task :validate do
  args = ENV["no_reachable"] ? " --no-reachable" : ""
  ruby "bin/validate#{args}"
end

desc "Run the test suite"
task :test do
  FileList["test/*_test.rb"].each { |f| ruby f }
end

desc "Serve docs/ locally at http://localhost:8000"
task :serve do
  require "webrick"
  server = WEBrick::HTTPServer.new(Port: 8000, DocumentRoot: File.expand_path(DOCS))
  trap("INT") { server.shutdown }
  puts "Serving #{DOCS}/ at http://localhost:8000 (Ctrl-C to stop)"
  server.start
end

task default: :test
