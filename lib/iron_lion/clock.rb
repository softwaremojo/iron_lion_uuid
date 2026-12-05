# frozen_string_literal: true

module IronLion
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
      @mutex.synchronize do
        current = now
        return tick_without_counter(current) unless @sequence_max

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

    private

    def tick_without_counter(current)
      @last = current if @last.nil? || current > @last
      [@last, nil]
    end
  end
end
