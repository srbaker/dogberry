# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/dogberry/metadata"

# Builds throwaway local git repos and runs metadata extraction against them.
# rugged clones from a local path just like a remote URL.
class MetadataTest < Minitest::Test
  SPEC_WITH_INDEX = <<~STON
    RwLoadSpecificationV2 {
      #specName : 'Foo',
      #projectName : 'Foo',
      #platformProperties : {
        'gemstone' : { #default : { } },
        'packageIndex' : {
          #description : 'A networking library for Rowan',   "required"
          #author : 'Jane Smith <jane@example.com>',         "required"
          #license : 'MIT',                                  "required"
          #keywords : [ 'networking', 'http' ],
          #homepage : 'https://example.com/foo',
          #deprecated : false
        }
      }
    }
  STON

  def make_repo(dir, spec:, tags: [])
    FileUtils.mkdir_p(File.join(dir, "rowan", "specs"))
    File.write(File.join(dir, "rowan", "specs", "Foo.ston"), spec) if spec
    Dir.chdir(dir) do
      system("git init -q -b main", exception: true)
      system("git config user.email t@t.co && git config user.name t", exception: true)
      system("git add -A && git commit -q -m init", exception: true)
      tags.each_with_index do |tag, i|
        # Empty commits so each tag points somewhere distinct.
        system("git commit -q --allow-empty -m release#{i}", exception: true) if i.positive?
        system("git tag #{tag}", exception: true)
      end
    end
  end

  def test_full_metadata_extraction
    Dir.mktmpdir do |root|
      repo = File.join(root, "Foo")
      make_repo(repo, spec: SPEC_WITH_INDEX, tags: %w[v0.9.0 v1.2.0 v1.10.0])

      result = Dogberry::Metadata.extract(repo)
      idx = result.index_record
      detail = result.detail_record

      assert_equal "Foo", idx[:name]
      assert_equal "1.10.0", idx[:version], "latest tag by semver, v-stripped"
      assert_equal "A networking library for Rowan", idx[:description]
      assert_equal "Jane Smith", idx[:author]
      assert_equal "MIT", idx[:license]
      assert_equal %w[networking http], idx[:keywords]
      assert_equal repo, idx[:gitUrl]

      assert_equal "jane@example.com", detail[:authorEmail]
      assert_equal "https://example.com/foo", detail[:homepage]
      assert_equal false, detail[:deprecated]
      assert_equal repo, detail[:repository]
      assert_empty result.warnings
    end
  end

  def test_missing_package_index_degrades_gracefully
    Dir.mktmpdir do |root|
      repo = File.join(root, "Bare")
      # A spec with no packageIndex block.
      make_repo(repo, spec: "RwLoadSpecificationV2 { #projectName : 'Bare' }", tags: %w[v2.0.0])

      result = Dogberry::Metadata.extract(repo)
      assert_equal "Bare", result.index_record[:name]
      assert_equal "2.0.0", result.index_record[:version]
      assert_equal "", result.index_record[:description]
      refute_empty result.warnings
      assert(result.warnings.any? { |w| w.include?("packageIndex") })
    end
  end

  def test_no_tags_sets_unreleased
    Dir.mktmpdir do |root|
      repo = File.join(root, "Untagged")
      make_repo(repo, spec: SPEC_WITH_INDEX, tags: [])

      result = Dogberry::Metadata.extract(repo)
      assert_equal "unreleased", result.index_record[:version]
      assert(result.warnings.any? { |w| w.include?("no git tags") })
    end
  end

  def test_no_specs_directory
    Dir.mktmpdir do |root|
      repo = File.join(root, "NoSpecs")
      FileUtils.mkdir_p(repo)
      File.write(File.join(repo, "README.md"), "hi")
      Dir.chdir(repo) do
        system("git init -q -b main", exception: true)
        system("git config user.email t@t.co && git config user.name t", exception: true)
        system("git add -A && git commit -q -m init", exception: true)
        system("git tag v1.0.0", exception: true)
      end

      result = Dogberry::Metadata.extract(repo)
      assert_equal "NoSpecs", result.index_record[:name]
      assert(result.warnings.any? { |w| w.include?("rowan/specs") })
    end
  end
end
