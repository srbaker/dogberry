# frozen_string_literal: true

require "rugged"
require "tmpdir"
require_relative "../ston"

module Dogberry
  # Extracts index metadata for a single package repository.
  #
  # Given a git URL, clones it (via rugged/libgit2), reads the Rowan load spec
  # under `rowan/specs/<Project>.ston`, pulls the `platformProperties` ->
  # 'packageIndex' dictionary, and resolves the version from the latest git tag.
  #
  # Missing metadata is tolerated: whatever can be gathered is returned, and any
  # problems are reported as warnings rather than raised, so one incomplete repo
  # never sinks the whole build.
  class Metadata
    # Fields promoted into the lightweight index record.
    INDEX_FIELDS = %i[name version description author license keywords gitUrl].freeze

    Result = Struct.new(:index_record, :detail_record, :warnings, keyword_init: true)

    def self.extract(git_url, workdir: nil)
      new(git_url, workdir: workdir).extract
    end

    def initialize(git_url, workdir: nil)
      @git_url = git_url
      @workdir = workdir
      @warnings = []
    end

    def extract
      Dir.mktmpdir("dogberry-") do |tmp|
        clone_dir = @workdir || File.join(tmp, "repo")
        repo = clone(clone_dir)
        version = latest_version(repo)
        spec = read_spec(clone_dir)
        index_meta = package_index(spec)

        name = resolve_name(spec, index_meta)
        detail = build_detail(name, version, index_meta, spec_comment: dig(spec, :comment))
        index = detail.slice(*INDEX_FIELDS)

        Result.new(index_record: index, detail_record: detail, warnings: @warnings)
      end
    end

    private

    def clone(dir)
      Rugged::Repository.clone_at(@git_url, dir)
    rescue Rugged::Error => e
      raise Error, "Failed to clone #{@git_url}: #{e.message}"
    end

    # Latest version = highest semver-ish git tag, with any leading 'v' stripped.
    # Returns nil (recorded as a warning) when the repo has no tags.
    def latest_version(repo)
      tags = repo.tags.map(&:name)
      if tags.empty?
        warn_about("no git tags found; version is unset")
        return nil
      end
      latest = tags.max_by { |t| version_key(t) }
      latest.sub(/\Av/, "")
    end

    # Sort key: array of integer components so 3.10.0 > 3.9.0. Non-numeric tags
    # sort below numeric ones.
    def version_key(tag)
      core = tag.sub(/\Av/, "").split(/[.+-]/)
      numeric = core.take_while { |part| part.match?(/\A\d+\z/) }.map(&:to_i)
      [numeric.empty? ? 0 : 1, numeric]
    end

    # Prefer rowan/specs/<Project>.ston; fall back to any single spec present.
    def read_spec(dir)
      specs_dir = File.join(dir, "rowan", "specs")
      unless Dir.exist?(specs_dir)
        warn_about("no rowan/specs directory; treating as unindexed")
        return nil
      end
      files = Dir.glob(File.join(specs_dir, "*.ston")).sort
      if files.empty?
        warn_about("rowan/specs contains no .ston spec")
        return nil
      end
      begin
        STON.read_file(files.first)
      rescue STON::Error => e
        warn_about("could not parse #{relative(dir, files.first)}: #{e.message}")
        nil
      end
    end

    # Navigate platformProperties -> 'packageIndex'. Works whether the spec is a
    # class-tagged object (RwLoadSpecificationV2 { ... }) or a bare map, since
    # TaggedObject delegates [].
    def package_index(spec)
      return nil if spec.nil?

      props = dig(spec, :platformProperties)
      if props.nil?
        warn_about("spec has no platformProperties; no index metadata")
        return nil
      end
      meta = dig(props, "packageIndex") || dig(props, :packageIndex)
      if meta.nil?
        warn_about("spec has no platformProperties.packageIndex block")
        return nil
      end
      meta
    end

    def resolve_name(spec, _index_meta)
      name = dig(spec, :projectName) || dig(spec, :specName)
      return name if name && !name.to_s.empty?

      # Fall back to the repo basename from the git URL.
      File.basename(@git_url.to_s.sub(/\.git\z/, ""))
    end

    def build_detail(name, version, meta, spec_comment: nil)
      meta ||= {}
      # Description falls back to the spec's #comment when packageIndex omits it,
      # so a repo that hasn't added the index block still gets a useful blurb.
      description = fetch(meta, :description) || spec_comment
      warn_about("packageIndex is missing required 'description'") if blank?(description)
      required(meta, :author)
      required(meta, :license)

      author, author_email = split_author(fetch(meta, :author))

      {
        name: name,
        version: version || "unreleased",
        description: description || "",
        author: author || "",
        authorEmail: author_email,
        license: fetch(meta, :license) || "",
        keywords: Array(fetch(meta, :keywords)),
        homepage: fetch(meta, :homepage),
        documentation: fetch(meta, :documentation),
        iconUrl: fetch(meta, :iconUrl),
        deprecated: fetch(meta, :deprecated) || false,
        repository: @git_url,
        gitUrl: @git_url
      }
    end

    # 'Jane Smith <jane@example.com>' -> ['Jane Smith', 'jane@example.com'].
    def split_author(raw)
      return [nil, nil] if raw.nil?

      if (m = raw.match(/\A(.*?)\s*<([^>]+)>\s*\z/))
        [m[1].strip, m[2].strip]
      else
        [raw.strip, nil]
      end
    end

    def required(meta, key)
      warn_about("packageIndex is missing required '#{key}'") if blank?(fetch(meta, key))
    end

    def blank?(value)
      value.nil? || value.to_s.strip.empty?
    end

    # Fetch a key that may be stored as a Symbol (#key) or String ('key').
    def fetch(meta, key)
      return nil if meta.nil?

      if meta.respond_to?(:key?) && meta.key?(key)
        meta[key]
      elsif meta.respond_to?(:key?) && meta.key?(key.to_s)
        meta[key.to_s]
      else
        meta[key] || meta[key.to_s]
      end
    end
    alias dig fetch

    def relative(base, path)
      path.sub(/\A#{Regexp.escape(base)}\/?/, "")
    end

    def warn_about(message)
      @warnings << "#{@git_url}: #{message}"
    end
  end
end
