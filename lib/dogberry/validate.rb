# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "../ston"

module Dogberry
  class Error < StandardError; end

  # Validates packages.ston — the source-of-truth list of package git URLs.
  #
  # Rules (matching the handoff spec):
  #   - valid STON array of strings
  #   - HTTPS only (no SSH / git@ / http)
  #   - each URL ends in `.git`
  #   - alphabetically sorted
  #   - no duplicates
  #   - reachable (git ls-remote succeeds)  [skip with check_reachable: false]
  #
  # Returns 0 when clean, 1 when any rule fails, printing each violation. This
  # drives the pull-request check.
  class Validate
    def self.run(root: Dir.pwd, check_reachable: true)
      new(root: root, check_reachable: check_reachable).run
    end

    def initialize(root: Dir.pwd, check_reachable: true)
      @packages_file = File.join(root, "packages.ston")
      @check_reachable = check_reachable
      @errors = []
    end

    def run
      urls = load_urls
      return fail_out if urls.nil?

      check_shape(urls)
      check_sorted(urls)
      check_duplicates(urls)
      check_reachability(urls) if @check_reachable && @errors.empty?

      if @errors.empty?
        puts "packages.ston OK — #{urls.length} package URL(s), all valid."
        0
      else
        fail_out
      end
    end

    private

    def load_urls
      unless File.exist?(@packages_file)
        @errors << "packages.ston not found at #{@packages_file}"
        return nil
      end

      data =
        begin
          STON.read_file(@packages_file)
        rescue STON::Error => e
          @errors << "not valid STON: #{e.message}"
          return nil
        end

      unless data.is_a?(Array)
        @errors << "top-level value must be a STON array"
        return nil
      end
      unless data.all? { |u| u.is_a?(String) }
        @errors << "every entry must be a string URL"
        return nil
      end
      data
    end

    def check_shape(urls)
      urls.each do |url|
        unless url.start_with?("https://")
          @errors << "must be HTTPS (no SSH/git@/http): #{url}"
        end
        unless url.end_with?(".git")
          @errors << "must end in .git: #{url}"
        end
      end
    end

    def check_sorted(urls)
      sorted = urls.sort
      return if urls == sorted

      first_bad = urls.each_index.find { |i| urls[i] != sorted[i] }
      @errors << "not alphabetically sorted (first out-of-order: #{urls[first_bad].inspect})"
    end

    def check_duplicates(urls)
      dups = urls.tally.select { |_, n| n > 1 }.keys
      dups.each { |url| @errors << "duplicate entry: #{url}" }
    end

    def check_reachability(urls)
      urls.each do |url|
        _out, _err, status = Open3.capture3("git", "ls-remote", url, chdir: Dir.tmpdir)
        @errors << "unreachable (git ls-remote failed): #{url}" unless status.success?
      end
    end

    def fail_out
      warn "packages.ston has #{@errors.length} problem(s):"
      @errors.each { |e| warn "  - #{e}" }
      1
    end
  end
end
