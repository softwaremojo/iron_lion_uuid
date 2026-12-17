# frozen_string_literal: true

module IronLion
  module UUID
    # Turns one line of the format DSL (`tenant bits: 20`) into a validated
    # field prototype. Offsets are assigned later, by Format.
    module Declaration
      Proto = Data.define(:name, :behavior, :bits)

      NAME = /\A[a-z_][a-z0-9_]*\z/

      # A field becomes a reader on its ids, so it may not shadow methods ids
      # rely on. Harmless Object methods (display, format, ...) stay available.
      RESERVED = (
        %i[class hash send public_send object_id freeze frozen? dup clone itself then tap
           is_a? kind_of? instance_of? respond_to? nil? method methods] +
        BasicObject.public_instance_methods + Comparable.public_instance_methods
      ).freeze

      module_function

      def parse(name, options)
        validate_name!(name)
        keyword = kind_keyword(name, options)
        type = Kinds.for_declaration(name, keyword)
        width = keyword ? options[keyword] : type::DEFAULT_WIDTH
        settings = keyword ? options.except(keyword) : options
        behavior, bits = type.declare(name, width, settings) do
          raise ConfigurationError, needs_width(name, options)
        end
        Proto.new(name:, behavior:, bits:)
      end

      # Checks a whole format's declarations and settles their order: one
      # leading time field (implied if absent), at most one counter, and spare
      # bits absorbed by a trailing random field.
      def arrange(declarations)
        declarations = declarations.dup
        check_unique!(declarations)
        check_time!(declarations)
        needs_time = declarations.none? { it.behavior.clock_source? }
        declarations.unshift(implied_time) if needs_time

        counters = declarations.select { it.behavior.sequence_source? }

        if counters.size > 1
          raise ConfigurationError,
                "a format has at most one counter; found #{counters.map(&:name).join(', ')}"
        end

        fill_remainder(declarations)
      end

      def check_unique!(declarations)
        duplicates = declarations.map(&:name).tally.select { |_, count| count > 1 }.keys
        return if duplicates.empty?

        raise ConfigurationError,
              "#{duplicates.join(', ')} declared more than once"
      end

      def check_time!(declarations)
        times = declarations.select { it.behavior.clock_source? }
        if times.size > 1
          raise ConfigurationError,
                "a format has one time field; found #{times.map(&:name).join(', ')}"
        end

        return if times.empty? || declarations.first.behavior.clock_source?

        raise ConfigurationError,
              "#{times.first.name} must be declared first: IDs sort by encoded time first"
      end

      def fill_remainder(declarations)
        used = declarations.sum(&:bits)
        spare = Layout::PAYLOAD_BITS - used

        if spare.negative?
          breakdown = declarations.map { "#{it.name} #{it.bits}" }.join(" + ")
          raise ConfigurationError,
                "#{breakdown} = #{used} bits, but a UUIDv8 holds #{Layout::PAYLOAD_BITS}; trim #{-spare}"
        end

        return declarations if spare.zero?

        if declarations.last.behavior.random_bits?
          last = declarations.pop
          declarations << last.with(bits: last.bits + spare)
        elsif declarations.any? { it.name == :random }
          raise ConfigurationError,
                "#{spare} bits are spare; declare `random` last so it can absorb them"
        else
          declarations << implied_random(spare)
        end
      end

      def implied_time
        parse(:created_at, {})
      end

      def implied_random(bits)
        parse(:random, bits: bits)
      end

      def validate_name!(name)
        unless name.to_s.match?(NAME)
          raise ConfigurationError,
                "#{name.inspect} is not a usable field name (use snake_case)"
        end
        return unless RESERVED.include?(name) || Id.public_method_defined?(name, false)

        raise ConfigurationError, "#{name} is reserved: ids already respond to ##{name}"
      end

      def kind_keyword(name, options)
        keywords = options.keys & Kinds.keywords
        return keywords.first if keywords.size <= 1

        raise ConfigurationError,
              "#{name} declares #{keywords.map { "#{it}:" }.join(' and ')}; give it exactly one kind"
      end

      # A declaration with no kind keyword may have a mistyped one (`bit: 20`).
      def needs_width(name, options)
        Suggestion.append(
          "#{name} needs a width, e.g. `#{name} bits: 16`",
          options.keys,
          Kinds.keywords,
          suffix: ":"
        )
      end
    end
  end
end
