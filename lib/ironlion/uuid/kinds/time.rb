# frozen_string_literal: true

module IronLion
  module UUID
    module Kinds
      # The leading timestamp, stored as milliseconds since its declared epoch.
      class Time < Base
        KEYWORD = :time
        BUILT_IN_NAME = :created_at
        DEFAULT_WIDTH = 48
        SPEC_KIND = :time
        OPTIONS = %i[epoch].freeze

        def initialize(name, epoch: 0)
          super(name)
          @epoch_ms = epoch_ms(name, epoch)
        end

        def clock_source? = true
        def spec_options = { epoch_ms: @epoch_ms }

        def to_millisecond(name, time)
          return time if time.is_a?(Integer)
          return (time.to_time.to_r * 1000).floor if time.respond_to?(:to_time)

          raise InvalidValueError,
                "#{name} must be a Time or Unix milliseconds, not #{time.inspect}"
        end

        def raw_value(field, generation) = encode_millisecond(field, generation.millisecond)

        def encode_explicit(field, value)
          unless value.is_a?(Integer) || value.is_a?(::Time)
            raise InvalidValueError,
                  "#{field.name} must be a Time or Unix milliseconds, not #{value.inspect}"
          end

          encode_millisecond(field, to_millisecond(field.name, value))
        end

        def decode(raw)
          millisecond = @epoch_ms + raw
          ::Time.at(millisecond / 1000, millisecond % 1000, :millisecond, in: "UTC")
        end

        private

        def encode_millisecond(field, millisecond)
          raw = millisecond - @epoch_ms
          return raw if raw.between?(0, field.max)

          bound_ms = @epoch_ms + (raw.negative? ? 0 : field.max)
          edge = raw.negative? ? "first" : "last"
          raise OverflowError,
                "#{utc_instant(millisecond)} is outside the #{field.bits}-bit range of #{field.name} " \
                "(#{edge} instant #{utc_instant(bound_ms)})"
        end

        def utc_instant(milliseconds)
          ::Time
            .at(Rational(milliseconds, 1000))
            .utc
            .strftime("%Y-%m-%d %H:%M:%S.%L UTC")
        end

        def parsed_epoch(name, epoch)
          # DateTime.parse can silently treat an unknown zone or an out-of-range
          # offset as UTC. Use Date._parse to validate the supplied offset before
          # conversion, then check that DateTime.parse preserved it. Drop these
          # checks once DateTime.parse rejects invalid zones and offsets and
          # preserves valid offsets on all supported Ruby versions.
          parts = Date._parse(epoch)
          if parts.key?(:zone) && (parts[:offset].nil? || parts[:offset].abs >= 86_400)
            raise ConfigurationError, "#{name} epoch: #{epoch.inspect} is not a date"
          end

          parsed = DateTime.parse(epoch)
          if parts.key?(:zone) && (parsed.offset * 86_400) != parts[:offset]
            raise ConfigurationError, "#{name} epoch: #{epoch.inspect} is not a date"
          end

          parsed
        end

        def epoch_ms(name, epoch)
          case epoch
          when Integer then epoch
          when String then (parsed_epoch(name, epoch).to_time.to_r * 1000).floor
          when Date then (epoch.to_datetime.to_time.to_r * 1000).floor
          else
            return (epoch.to_time.to_r * 1000).floor if epoch.respond_to?(:to_time)

            raise ConfigurationError,
                  "#{name} epoch: must be a Time, a Date, a date string or Unix milliseconds"
          end
        rescue ArgumentError
          raise ConfigurationError, "#{name} epoch: #{epoch.inspect} is not a date"
        end
      end
    end
  end
end
