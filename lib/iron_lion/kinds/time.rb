# frozen_string_literal: true

module IronLion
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

        raise InvalidValueError, "#{name} must be a Time or Unix milliseconds, not #{time.inspect}"
      end

      def raw_value(field, generation)
        millisecond = generation.millisecond
        raw = millisecond - @epoch_ms
        return raw if raw.between?(0, field.max)

        bound_ms = @epoch_ms + (raw.negative? ? 0 : field.max)
        edge = raw.negative? ? "first" : "last"
        raise OverflowError,
              "#{utc_instant(millisecond)} is outside the #{field.bits}-bit range of #{field.name} " \
              "(#{edge} instant #{utc_instant(bound_ms)})"
      end

      def decode(raw)
        millisecond = @epoch_ms + raw
        ::Time.at(millisecond / 1000, millisecond % 1000, :millisecond, in: "UTC")
      end

      def sql_type = "timestamptz"
      def sql_row(_field) = nil

      def sql_encode(field, **)
        now = "floor(extract(epoch FROM coalesce(#{identifier(field.name)}, clock_timestamp())) * 1000)"
        "iron_lion_int_bits(#{now} - #{@epoch_ms}, #{field.bits}, #{literal(field.name)})"
      end

      private

      def utc_instant(milliseconds) = ::Time.at(Rational(milliseconds, 1000)).utc.strftime("%Y-%m-%d %H:%M:%S.%L UTC")

      def parsed_epoch(name, epoch)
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

          raise ConfigurationError, "#{name} epoch: must be a Time, a Date, a date string or Unix milliseconds"
        end
      rescue ArgumentError
        raise ConfigurationError, "#{name} epoch: #{epoch.inspect} is not a date"
      end
    end
  end
end
