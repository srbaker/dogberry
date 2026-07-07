# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/ston"

class STONReaderTest < Minitest::Test
  def test_primitives
    assert_nil STON.read("nil")
    assert_equal true, STON.read("true")
    assert_equal false, STON.read("false")
    assert_equal 42, STON.read("42")
    assert_equal(-7, STON.read("-7"))
    assert_in_delta 3.14, STON.read("3.14")
    assert_in_delta 1.5e3, STON.read("1.5e3")
  end

  def test_strings
    assert_equal "hello", STON.read("'hello'")
    assert_equal "it's here", STON.read("'it''s here'")
    assert_equal "", STON.read("''")
  end

  def test_symbols
    assert_equal :description, STON.read("#description")
    assert_equal :"with spaces", STON.read("#'with spaces'")
    assert_equal :"3.7.4", STON.read("#'3.7.4'")
  end

  def test_character
    assert_equal STON::Character.new("a"), STON.read("$a")
  end

  def test_array
    assert_equal %w[a b c], STON.read("[ 'a', 'b', 'c' ]")
    assert_equal [], STON.read("[]")
    assert_equal [1, 2, 3], STON.read("[1,2,3]")
  end

  def test_trailing_comma_tolerated
    assert_equal %w[a b], STON.read("[ 'a', 'b', ]")
    assert_equal({ name: "Foo" }, STON.read("{ #name : 'Foo', }"))
  end

  def test_map_with_symbol_keys
    result = STON.read("{ #name : 'Foo', #version : '1.0' }")
    assert_equal({ name: "Foo", version: "1.0" }, result)
  end

  def test_map_with_string_keys
    result = STON.read("{ 'packageIndex' : { #license : 'MIT' } }")
    assert_equal({ "packageIndex" => { license: "MIT" } }, result)
  end

  def test_double_quoted_comments_are_skipped
    text = <<~STON
      {
        #description : 'A concise description',       "required"
        #author : 'Jane Smith',                       "required; email optional"
        #license : 'MIT'                              "required; SPDX id"
      }
    STON
    result = STON.read(text)
    assert_equal "A concise description", result[:description]
    assert_equal "Jane Smith", result[:author]
    assert_equal "MIT", result[:license]
  end

  def test_class_tagged_object_navigable_as_map
    text = <<~STON
      RwLoadSpecificationV2 {
        #specName : 'Foo',
        #projectName : 'Foo',
        #platformProperties : {
          'gemstone' : { #default : { } },
          'packageIndex' : {
            #description : 'A networking library',
            #author : 'Jane Smith <jane@example.com>',
            #license : 'MIT',
            #keywords : [ 'networking', 'http' ],
            #deprecated : false
          }
        }
      }
    STON
    spec = STON.read(text)
    assert_instance_of STON::TaggedObject, spec
    assert_equal "RwLoadSpecificationV2", spec.class_name
    assert_equal "Foo", spec[:projectName]
    idx = spec[:platformProperties]["packageIndex"]
    assert_equal "A networking library", idx[:description]
    assert_equal %w[networking http], idx[:keywords]
    assert_equal false, idx[:deprecated]
  end

  def test_packages_ston_shape
    text = <<~STON
      [
        'https://github.com/example/Alpha.git',
        'https://github.com/example/Beta.git'
      ]
    STON
    assert_equal(
      ["https://github.com/example/Alpha.git", "https://github.com/example/Beta.git"],
      STON.read(text)
    )
  end

  def test_rejects_trailing_content
    assert_raises(STON::ParseError) { STON.read("42 43") }
  end

  def test_rejects_unterminated_string
    assert_raises(STON::ParseError) { STON.read("'oops") }
  end
end

class STONWriterTest < Minitest::Test
  def test_write_primitives
    assert_equal "nil", STON.write(nil)
    assert_equal "true", STON.write(true)
    assert_equal "42", STON.write(42)
    assert_equal "'hi'", STON.write("hi")
    assert_equal "'it''s'", STON.write("it's")
    assert_equal "#name", STON.write(:name)
    assert_equal "#'with spaces'", STON.write(:"with spaces")
  end

  def test_write_compact_map_and_array
    assert_equal "[1,2,3]", STON.write([1, 2, 3])
    assert_equal "{#name:'Foo'}", STON.write({ name: "Foo" })
  end

  def test_write_pretty_map
    out = STON.write_pretty({ name: "Foo", keywords: %w[a b] })
    expected = <<~STON.chomp
      {
        #name : 'Foo',
        #keywords : [
          'a',
          'b'
        ]
      }
    STON
    assert_equal expected, out
  end

  def test_write_tagged_object
    obj = STON::TaggedObject.new("Point", { x: 1, y: 2 })
    assert_equal "Point{#x:1,#y:2}", STON.write(obj)
  end
end

class STONRoundTripTest < Minitest::Test
  RECORD = {
    name: "Zinc",
    version: "3.0.0",
    description: "HTTP components",
    author: "Sven Van Caekenberghe",
    license: "MIT",
    keywords: %w[http server client],
    gitUrl: "https://github.com/svenvc/zinc.git",
    deprecated: false,
    homepage: nil
  }.freeze

  def test_index_record_round_trips
    index = [RECORD]
    reparsed = STON.read(STON.write_pretty(index))
    assert_equal index, reparsed
  end

  def test_compact_round_trips
    reparsed = STON.read(STON.write(RECORD))
    assert_equal RECORD, reparsed
  end
end
