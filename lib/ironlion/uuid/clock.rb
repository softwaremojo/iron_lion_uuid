# frozen_string_literal: true

module IronLion
  module UUID
    # Allocates timestamps for one format instance. With a counter, the
    # (millisecond, sequence) pair strictly increases in allocation order.
    # The clock borrows the next millisecond only when the counter runs out,
    # so encoded time can get ahead of wall time rather than blocking.
    # Without a counter, it holds the last millisecond during rollback.
    class Clock
      attr_writer :source

      def initialize(sequence_max = nil, source: nil)
        @sequence_max = sequence_max

        @source = source || lambda {
          Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond)
        }

        @mutex = Mutex.new
        @last = sequence_max ? -1 : nil
        @sequence = 0
      end

      def now
        @source.call
      end

      def tick
        return with_counterless_timestamp { |millisecond| [millisecond, nil] } unless @sequence_max

        @mutex.synchronize do
          current = now

          if current > @last
            @last = current
            @sequence = 0
          elsif @sequence < @sequence_max
            @sequence += 1
          else
            @last += 1
            @sequence = 0
          end

          [@last, @sequence]
        end
      end

      # Commit the hold only after the timestamp has been encoded successfully.
      def with_counterless_timestamp
        @mutex.synchronize do
          current = now
          millisecond = @last && @last > current ? @last : current
          result = yield millisecond
          @last = millisecond
          result
        end
      end
    end
  end
end
