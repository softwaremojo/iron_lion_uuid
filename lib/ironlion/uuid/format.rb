# frozen_string_literal: true

module IronLion
  module UUID
    # A complete, validated layout of 122 payload bits. Build one with
    # IronLion::UUID.configure or IronLion::UUID.define rather than directly.
    #
    # The leading time field sorts IDs by encoded millisecond first.
    # Bits left over after the declared fields become a trailing `random`.
    class Format
      SPEC_VERSION = 1

      Generation = Data.define(:record, :values, :millisecond, :sequence)
      private_constant :Generation

      attr_reader :fields, :clock

      def initialize(declarations)
        offset = 0

        @fields = Declaration.arrange(declarations).map do |proto|
          field = Field.new(
            name: proto.name,
            behavior: proto.behavior,
            bits: proto.bits,
            offset: offset
          )

          offset += proto.bits
          field
        end.freeze

        @by_name = @fields.to_h { [it.name, it] }.freeze
        @time = @fields.first
        @counter = @fields.find { it.behavior.sequence_source? }
        @clock = Clock.new(@counter&.max)
        @id_class = build_id_class

        freeze
      end

      def field_names = @by_name.keys

      # Fields with a `from:` resolver. Resolvers only run in Ruby, so ids for
      # a format with any of them are minted in Ruby rather than by the database.
      def from_fields = fields.reject { it.behavior.resolver.nil? }

      def generate(record = nil, **values)
        reject_unknown! values
        return generate_without_counter(record, values) unless @counter || values[@time.name]

        millisecond, sequence = timestamp(values)
        generation = Generation.new(record:, values:, millisecond:, sequence:)

        pack { |field| field.behavior.raw_value(field, generation) }
      end

      # Encodes fully resolved inputs without minting or resolving any values.
      def encode(**values)
        reject_unknown! values

        pack do |field|
          value = values.fetch(field.name) do
            raise MissingValueError, "no value for #{field.name}; pass it to Format#encode"
          end
          field.behavior.encode_explicit(field, value)
        end
      end

      def parse(input)
        uuid = case input
               when Id then input.to_i
               when Integer then input
               else Layout.from_string(input.to_s)
               end

        @id_class.new(self, uuid)
      end

      # Decodes one field from a payload.
      def read(payload, name)
        field = @by_name.fetch(name) do
          message = "this format has no #{name} field (it has #{field_names.join(', ')})"
          raise UnknownFieldError, Suggestion.append(message, name, field_names)
        end

        field.behavior.decode(field.extract(payload))
      end

      def model_field = fields.find { it.behavior.model_number? }

      # Resolves a model class, name, or number through this format's model field.
      def model_id(model)
        field = model_field or
          raise ConfigurationError, "this format has no model field"

        field.behavior.encode(field, model)
      end

      # The language-neutral description other back ends (SQL, Rust) consume.
      def to_h
        {
          spec_version: SPEC_VERSION,
          version: 8,
          payload_bits: Layout::PAYLOAD_BITS,
          fields: @fields.map(&:to_h)
        }
      end

      def inspect
        "#<IronLion::UUID::Format #{@fields.map { "#{it.name}:#{it.bits}" }.join(' ')}>"
      end

      private

      def generate_without_counter(record, values)
        # A resolver can run application code. Resolve fields before taking the
        # clock lock so the lock only covers timestamp encoding and ID assembly.
        generation = Generation.new(record:, values:, millisecond: nil, sequence: nil)
        suffix = @fields.drop(1).sum do |field|
          field.shift_into_payload(field.behavior.raw_value(field, generation))
        end

        @clock.with_counterless_timestamp do |millisecond|
          raw_time = @time.behavior.encode_explicit(@time, millisecond)
          build_id(@time.shift_into_payload(raw_time) | suffix)
        end
      end

      def pack
        payload = @fields.sum { |field| field.shift_into_payload(yield(field)) }
        build_id(payload)
      end

      def build_id(payload)
        @id_class.new(self, Layout.to_uuid(payload))
      end

      def reject_unknown!(values)
        unknown = values.keys - field_names
        return if unknown.empty?

        unknown_fields = unknown.map(&:inspect).join(", ")
        known_fields = field_names.join(", ")
        message = "unknown field #{unknown_fields}; this format has #{known_fields}"
        raise UnknownFieldError, Suggestion.append(message, unknown, field_names)
      end

      def timestamp(values)
        given = values[@time.name]
        return @clock.tick unless given

        millisecond = @time.behavior.to_millisecond(@time.name, given)
        [millisecond, @counter && SecureRandom.random_number(@counter.max + 1)]
      end

      def build_id_class
        names = field_names

        Class.new(Id) do
          names.each { |name| define_method(name) { self[name] } }
        end
      end
    end
  end
end
