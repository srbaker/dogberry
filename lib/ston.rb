# frozen_string_literal: true

# STON — Smalltalk Object Notation, pure-Ruby reader + writer.
#
# STON (https://github.com/svenvc/ston) is a JSON-superset interchange format
# used across the Smalltalk world. Compared to JSON it adds:
#   - single-quoted strings ('' escapes a quote)     'it''s here'
#   - symbols                                         #description  #'with spaces'
#   - characters                                      $a
#   - class-tagged objects                            ClassName { ... }  ClassName [ ... ]
#   - references                                      @1        (parsed, not resolved)
#   - "double-quoted comments" anywhere between tokens
#   - associations inside maps use ':'                { #k : 'v' }
#
# This is a self-contained, dependency-free implementation covering the subset
# Dogberry needs: reading Rowan load specs and packages.ston, and writing our
# generated index/detail records. It is written to be extractable as a
# standalone library.
#
# Ruby mapping:
#   STON string   <-> String
#   STON symbol   <-> Symbol
#   STON map      <-> Hash        (keys keep their STON type: symbols stay Symbols)
#   STON array    <-> Array
#   STON number   <-> Integer / Float
#   nil/true/false<-> nil/true/false
#   STON character<-> STON::Character (wraps a 1-char String)
#   ClassName{..} <-> STON::TaggedObject (class name + underlying Hash/Array),
#                     which also behaves like its payload for [] access.
#
# Public API mirrors the Smalltalk `STON` facade:
#   STON.read(string_or_io)      -> Ruby object
#   STON.read_file(path)         -> Ruby object
#   STON.write(obj)              -> compact STON String
#   STON.write_pretty(obj)       -> indented STON String
module STON
  class Error < StandardError; end
  class ParseError < Error
    attr_reader :position
    def initialize(message, position)
      @position = position
      super("#{message} (at position #{position})")
    end
  end

  # A STON character literal, e.g. $a. Wraps the underlying one-character String.
  class Character
    attr_reader :value
    def initialize(value)
      @value = value
    end

    def ==(other)
      other.is_a?(Character) && other.value == value
    end
    alias eql? ==

    def hash
      value.hash
    end

    def to_s
      value
    end
  end

  # A class-tagged object, e.g. `RwLoadSpecificationV2 { ... }`. Holds the class
  # name and the payload (a Hash for `{}` or an Array for `[]`). Delegates `[]`
  # and enumeration to the payload so callers can navigate tagged maps as if
  # they were plain maps (which is all Dogberry needs).
  class TaggedObject
    include Enumerable

    attr_reader :class_name, :payload

    def initialize(class_name, payload)
      @class_name = class_name
      @payload = payload
    end

    def [](key)
      @payload[key]
    end

    def key?(key)
      @payload.respond_to?(:key?) && @payload.key?(key)
    end

    def each(&block)
      @payload.each(&block)
    end

    def ==(other)
      other.is_a?(TaggedObject) &&
        other.class_name == class_name &&
        other.payload == payload
    end
    alias eql? ==

    def hash
      [class_name, payload].hash
    end
  end

  module_function

  def read(source)
    text = source.respond_to?(:read) ? source.read : source.to_s
    Reader.new(text).read_top_level
  end

  def read_file(path)
    read(File.read(path, encoding: "UTF-8"))
  end

  def write(object)
    Writer.new(pretty: false).write(object)
  end

  def write_pretty(object)
    Writer.new(pretty: true).write(object)
  end

  # --- Reader --------------------------------------------------------------

  class Reader
    def initialize(text)
      @text = text
      @pos = 0
      @len = text.length
    end

    def read_top_level
      value = read_value
      skip_whitespace_and_comments
      unless at_end?
        raise ParseError.new("Unexpected trailing content #{current.inspect}", @pos)
      end
      value
    end

    private

    def read_value
      skip_whitespace_and_comments
      raise ParseError.new("Unexpected end of input", @pos) if at_end?

      c = current
      case c
      when "{" then read_map
      when "[" then read_array
      when "'" then read_string
      when "#" then read_symbol
      when "$" then read_character
      when "@" then read_reference
      when "-", "0".."9" then read_number
      else
        if letter?(c)
          read_word # nil / true / false / a class-tagged object
        else
          raise ParseError.new("Unexpected character #{c.inspect}", @pos)
        end
      end
    end

    # nil / true / false, or an identifier that tags an object: `Class { ... }`.
    def read_word
      start = @pos
      advance while !at_end? && identifier_char?(current)
      word = @text[start...@pos]

      case word
      when "nil" then return nil
      when "true" then return true
      when "false" then return false
      end

      skip_whitespace_and_comments
      case (at_end? ? nil : current)
      when "{" then TaggedObject.new(word, read_map)
      when "[" then TaggedObject.new(word, read_array)
      else
        raise ParseError.new("Unknown bareword #{word.inspect}; expected nil/true/false or a class-tagged { }/[ ]", start)
      end
    end

    def read_map
      expect("{")
      result = {}
      skip_whitespace_and_comments
      if current == "}"
        advance
        return result
      end
      loop do
        key = read_value
        skip_whitespace_and_comments
        expect(":")
        value = read_value
        result[key] = value
        break unless consume_separator("}")
      end
      expect("}")
      result
    end

    def read_array
      expect("[")
      result = []
      skip_whitespace_and_comments
      if current == "]"
        advance
        return result
      end
      loop do
        result << read_value
        break unless consume_separator("]")
      end
      expect("]")
      result
    end

    # After reading an element, decide whether more follow. Handles an optional
    # comma and a trailing comma before the closing bracket. Returns true if the
    # caller should read another element.
    def consume_separator(closing)
      skip_whitespace_and_comments
      if current == ","
        advance
        skip_whitespace_and_comments
        return current != closing # trailing comma -> stop
      end
      false
    end

    def read_string
      expect("'")
      buffer = +""
      until at_end?
        c = current
        if c == "'"
          advance
          if current == "'" # doubled quote -> literal quote
            buffer << "'"
            advance
          else
            return buffer
          end
        else
          buffer << c
          advance
        end
      end
      raise ParseError.new("Unterminated string", @pos)
    end

    def read_symbol
      expect("#")
      if current == "'"
        return read_string.to_sym
      end
      start = @pos
      advance while !at_end? && symbol_char?(current)
      if @pos == start
        raise ParseError.new("Empty symbol", @pos)
      end
      @text[start...@pos].to_sym
    end

    def read_character
      expect("$")
      raise ParseError.new("Unterminated character literal", @pos) if at_end?
      ch = current
      advance
      Character.new(ch)
    end

    # References like @1. We parse and preserve the id but do not resolve them;
    # Dogberry's inputs don't use shared references in the paths we navigate.
    def read_reference
      expect("@")
      start = @pos
      advance while !at_end? && digit?(current)
      raise ParseError.new("Malformed reference", start) if @pos == start
      { __ston_reference__: Integer(@text[start...@pos]) }
    end

    def read_number
      start = @pos
      advance if current == "-"
      advance while !at_end? && digit?(current)
      is_float = false
      if current == "." && digit?(peek(1))
        is_float = true
        advance
        advance while !at_end? && digit?(current)
      end
      if current == "e" || current == "E"
        is_float = true
        advance
        advance if current == "+" || current == "-"
        advance while !at_end? && digit?(current)
      end
      token = @text[start...@pos]
      is_float ? Float(token) : Integer(token)
    end

    # --- lexing helpers ---

    def skip_whitespace_and_comments
      loop do
        advance while !at_end? && whitespace?(current)
        if current == '"'
          advance
          advance until at_end? || current == '"'
          raise ParseError.new("Unterminated comment", @pos) if at_end?
          advance # closing quote
        else
          break
        end
      end
    end

    def expect(char)
      if at_end? || current != char
        raise ParseError.new("Expected #{char.inspect} but found #{(at_end? ? 'end of input' : current).inspect}", @pos)
      end
      advance
    end

    def current
      @pos < @len ? @text[@pos] : nil
    end

    def peek(n)
      idx = @pos + n
      idx < @len ? @text[idx] : nil
    end

    def advance
      @pos += 1
    end

    def at_end?
      @pos >= @len
    end

    def whitespace?(c)
      c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\f"
    end

    def digit?(c)
      c && c >= "0" && c <= "9"
    end

    def letter?(c)
      c && ((c >= "a" && c <= "z") || (c >= "A" && c <= "Z"))
    end

    def identifier_char?(c)
      letter?(c) || digit?(c) || c == "_"
    end

    # Bare symbol characters: identifiers plus a few path/version chars. `:` is
    # deliberately excluded — it is the map association separator, so keyword
    # symbols (#at:put:) must use the quoted form (#'at:put:').
    def symbol_char?(c)
      identifier_char?(c) || c == "." || c == "/" || c == "-"
    end
  end

  # --- Writer --------------------------------------------------------------

  class Writer
    def initialize(pretty: false, indent: "  ")
      @pretty = pretty
      @indent = indent
    end

    def write(object)
      out = +""
      write_value(object, out, 0)
      out
    end

    private

    def write_value(object, out, depth)
      case object
      when nil then out << "nil"
      when true then out << "true"
      when false then out << "false"
      when Integer then out << object.to_s
      when Float then out << object.to_s
      when Symbol then write_symbol(object, out)
      when String then write_string(object, out)
      when Character then out << "$" << object.value
      when Array then write_array(object, out, depth)
      when Hash then write_map(object, out, depth)
      when TaggedObject
        out << object.class_name
        out << " " if @pretty
        write_value(object.payload, out, depth)
      else
        raise Error, "Cannot serialize #{object.class}: #{object.inspect}"
      end
    end

    def write_string(str, out)
      out << "'" << str.gsub("'", "''") << "'"
    end

    def write_symbol(sym, out)
      name = sym.to_s
      if name =~ /\A[A-Za-z_][A-Za-z0-9_.\/-]*\z/
        out << "#" << name
      else
        out << "#"
        write_string(name, out)
      end
    end

    def write_array(array, out, depth)
      if array.empty?
        out << "[]"
        return
      end
      if @pretty
        out << "[\n"
        array.each_with_index do |elem, i|
          out << (@indent * (depth + 1))
          write_value(elem, out, depth + 1)
          out << "," unless i == array.length - 1
          out << "\n"
        end
        out << (@indent * depth) << "]"
      else
        out << "["
        array.each_with_index do |elem, i|
          out << "," if i.positive?
          write_value(elem, out, depth)
        end
        out << "]"
      end
    end

    def write_map(map, out, depth)
      if map.empty?
        out << "{}"
        return
      end
      entries = map.to_a
      if @pretty
        out << "{\n"
        entries.each_with_index do |(key, value), i|
          out << (@indent * (depth + 1))
          write_value(key, out, depth + 1)
          out << " : "
          write_value(value, out, depth + 1)
          out << "," unless i == entries.length - 1
          out << "\n"
        end
        out << (@indent * depth) << "}"
      else
        out << "{"
        entries.each_with_index do |(key, value), i|
          out << "," if i.positive?
          write_value(key, out, depth)
          out << ":"
          write_value(value, out, depth)
        end
        out << "}"
      end
    end
  end
end
