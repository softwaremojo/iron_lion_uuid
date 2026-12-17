# frozen_string_literal: true

module IronLion
  module UUID
    # A minted or parsed id. Each format has its own subclass with a reader
    # per field, so `id.tenant` and `id[:tenant]` both work.
    #
    # IDs compare by their 128-bit value, starting with the encoded timestamp.
    class Id
      include Comparable

      attr_reader :format

      def initialize(format, uuid)
        @format = format
        @uuid = uuid
        @payload = Layout.to_payload(uuid)
        freeze
      end

      def to_i = @uuid

      def to_s = Layout.hyphenate(@uuid)
      alias to_str to_s

      def [](name) = format.read(@payload, name.to_sym)

      def to_h = format.fields.to_h { [it.name, self[it.name]] }

      # The record this id belongs to, found through its model field:
      # IronLion::UUID.parse(uuid).record # => #<Order id: "01a1…">
      def record
        field = format.model_field
        unless field
          raise Error,
                "this format has no model field, so an id cannot say which record it names"
        end

        model = self[field.name]
        return model.find(to_s) if model.respond_to?(:find)

        raise Error,
              "#{self} names model #{model.inspect}, which is not a loaded class that can find records"
      end

      def <=>(other)
        to_i <=> other.to_i if other.is_a?(Id)
      end

      def ==(other)
        other.is_a?(Id) && to_i == other.to_i
      end
      alias eql? ==

      def hash = [Id, @uuid].hash

      def inspect
        shown = format.fields.reject { it.behavior.random_bits? }
        details = shown.map { |field| "#{field.name}=#{show(self[field.name])}" }
        "#<IronLion::UUID::Id #{self} #{details.join(' ')}>"
      end

      private

      def show(value)
        case value
        when Time then value.strftime("%Y-%m-%d %H:%M:%S.%L UTC")
        when Module then value.name
        when Location then value.geohash
        else value.inspect
        end
      end
    end
  end
end
