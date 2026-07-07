# frozen_string_literal: true

require "json"
require "fileutils"
require_relative "../ston"
require_relative "metadata"

module Dogberry
  class Error < StandardError; end

  # Reads packages.ston, extracts metadata for each package, and writes the
  # generated site data into docs/:
  #
  #   docs/index.ston            canonical lightweight index (STON)
  #   docs/index.json            JSON convenience copy
  #   docs/data.js               window.DOGBERRY_DATA = [...]  (no-fetch bootstrap)
  #   docs/packages/<Name>.ston  canonical per-package detail (STON)
  #   docs/packages/<Name>.json  JSON convenience copy
  #
  # STON is the source of truth; JSON/data.js are emitted alongside it so the
  # browser needs no STON parser and a future GemStone/S app can read the STON.
  class Build
    def self.run(root: Dir.pwd)
      new(root: root).run
    end

    def initialize(root: Dir.pwd)
      @root = root
      @packages_file = File.join(root, "packages.ston")
      @docs = File.join(root, "docs")
      @packages_dir = File.join(@docs, "packages")
    end

    def run
      urls = read_package_list
      puts "Building index from #{urls.length} package(s)..."

      index_records = []
      all_warnings = []

      urls.each do |url|
        print "  #{url} ... "
        begin
          result = Metadata.extract(url)
          index_records << result.index_record
          write_detail(result.detail_record)
          all_warnings.concat(result.warnings)
          puts "ok#{result.warnings.empty? ? '' : " (#{result.warnings.length} warning(s))"}"
        rescue Dogberry::Error => e
          # A clone/hard failure for one package: skip it, keep building.
          all_warnings << "#{url}: #{e.message}"
          puts "SKIPPED (#{e.message})"
        end
      end

      index_records.sort_by! { |r| r[:name].to_s.downcase }
      write_index(index_records)

      report(index_records, all_warnings)
      0
    end

    private

    def read_package_list
      unless File.exist?(@packages_file)
        raise Error, "packages.ston not found at #{@packages_file}"
      end

      data =
        begin
          STON.read_file(@packages_file)
        rescue STON::Error => e
          raise Error, "packages.ston is not valid STON: #{e.message}"
        end

      unless data.is_a?(Array) && data.all? { |u| u.is_a?(String) }
        raise Error, "packages.ston must be a STON array of URL strings"
      end
      data
    end

    def write_index(records)
      FileUtils.mkdir_p(@docs)
      File.write(File.join(@docs, "index.ston"), STON.write_pretty(records) + "\n")
      File.write(File.join(@docs, "index.json"), JSON.pretty_generate(jsonable(records)) + "\n")
      File.write(
        File.join(@docs, "data.js"),
        "window.DOGBERRY_DATA = #{JSON.generate(jsonable(records))};\n"
      )
    end

    def write_detail(record)
      FileUtils.mkdir_p(@packages_dir)
      name = record[:name].to_s
      File.write(File.join(@packages_dir, "#{name}.ston"), STON.write_pretty(record) + "\n")
      File.write(File.join(@packages_dir, "#{name}.json"), JSON.pretty_generate(jsonable(record)) + "\n")
    end

    # Convert STON-shaped Ruby (symbol keys, nil, arrays) into JSON-friendly
    # structures: string keys, symbols stringified.
    def jsonable(object)
      case object
      when Hash
        object.each_with_object({}) { |(k, v), h| h[k.to_s] = jsonable(v) }
      when Array
        object.map { |e| jsonable(e) }
      when Symbol
        object.to_s
      when STON::Character
        object.value
      else
        object
      end
    end

    def report(records, warnings)
      puts
      puts "Wrote #{records.length} package(s) to #{relative(@docs)}/"
      return if warnings.empty?

      puts "\n#{warnings.length} warning(s):"
      warnings.each { |w| puts "  - #{w}" }
    end

    def relative(path)
      path.sub(/\A#{Regexp.escape(@root)}\/?/, "")
    end
  end
end
