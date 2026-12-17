# frozen_string_literal: true

module IronLion
  module UUID
    # One named run of bits in a format's payload. Offsets count from the most
    # significant payload bit, so the first field is the primary sort key.
    Field = Data.define(:name, :behavior, :bits, :offset) do
      def max = (1 << bits) - 1

      def shift = Layout::PAYLOAD_BITS - offset - bits

      def extract(payload) = (payload >> shift) & max

      def shift_into_payload(raw) = raw << shift

      def kind = behavior.spec_kind

      # The width as it was declared, e.g. "bits: 20", "chars: 6", "h3: 9".
      def declared_width = behavior.declared_width(bits)

      def to_h = { name:, kind:, bits:, offset:, **behavior.spec_attributes(name) }
    end
  end
end
