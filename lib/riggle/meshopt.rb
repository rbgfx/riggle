# frozen_string_literal: true

module Riggle
  # Decodes buffer views of glTF files with EXT_meshopt_compression or KHR_meshopt_compression, for
  # example from gltfpack. The names follow the bitstream in the specification of the KHR extension.
  module Meshopt
    NAMES = %w[KHR_meshopt_compression EXT_meshopt_compression].freeze
    STRIDES = { "OCTAHEDRAL" => [4, 8], "QUATERNION" => [8], "COLOR" => [4, 8] }.each_value(&:freeze).freeze
    ZEROS = Array.new(16, 0).freeze
    # The values that a byte holds with 1, 2, or 4 bits for each.
    CODES = {
      1 => Array.new(256) { |byte| Array.new(8) { |place| byte[place] } },
      2 => Array.new(256) { |byte| [byte >> 6, (byte >> 4) & 3, (byte >> 2) & 3, byte & 3] },
      4 => Array.new(256) { |byte| [byte >> 4, byte & 15] }
    }.each_value { |list| list.each(&:freeze).freeze }.freeze
    # The bits of a delta for each mode of a group: in version 0, and for the control modes 0 and 1 of version 1.
    OLD_BITS = [0, 2, 4, 8].freeze
    CONTROL_BITS = [[0, 1, 2, 4], [1, 2, 4, 8]].each(&:freeze).freeze
    BYTE_DELTAS = Array.new(256) { |value| value.odd? ? 255 - (value >> 1) : value >> 1 }.freeze
    private_constant :STRIDES, :ZEROS, :CODES, :OLD_BITS, :CONTROL_BITS, :BYTE_DELTAS

    # Reads the part of a stream before its tail.
    class Stream
      def initialize(data, tail)
        @data = data
        @at = 1
        @limit = data.bytesize - tail
        raise ArgumentError, "meshopt data is truncated" if @limit < 1
      end

      def byte
        raise ArgumentError, "meshopt data is truncated" if @at >= @limit

        @at += 1
        @data.getbyte(@at - 1)
      end

      def bytes(count)
        raise ArgumentError, "meshopt data is truncated" if @at + count > @limit

        @at += count
        @data.unpack("C#{count}", offset: @at - count)
      end

      def varint
        value = shift = 0
        5.times do
          part = byte
          value |= (part & 127) << shift
          return value & 0xffffffff if part < 128

          shift += 7
        end
        raise ArgumentError, "meshopt data holds an invalid number"
      end

      def finish
        raise ArgumentError, "meshopt data is longer than its count" unless @at == @limit
      end
    end
    private_constant :Stream

    module_function

    def decode(data, mode:, count:, stride:, filter: "NONE")
      raise ArgumentError, "invalid meshopt count or stride" unless [count, stride].all?(Integer) && count >= 0 && stride.positive?

      case mode
      when "ATTRIBUTES"
        valid = (stride % 4).zero? && stride <= 256 && STRIDES.fetch(filter, [stride]).include?(stride)
        raise ArgumentError, "invalid meshopt stride: #{stride}" unless valid

        apply_filter(attributes(data, count, stride), filter, stride)
      when "TRIANGLES", "INDICES"
        raise ArgumentError, "invalid meshopt stride: #{stride}" unless [2, 4].include?(stride)
        raise ArgumentError, "invalid meshopt count or filter" unless filter == "NONE" && (mode == "INDICES" || (count % 3).zero?)

        (mode == "INDICES" ? indices(data, count) : triangles(data, count / 3)).pack(stride == 2 ? "S<*" : "L<*")
      else raise ArgumentError, "invalid meshopt mode: #{mode.inspect}"
      end
    end

    # Each four bytes of an element form a channel, which holds their deltas in four separate rows.
    def attributes(data, count, stride)
      version = { 0xa0 => 0, 0xa1 => 1 }.fetch(data.getbyte(0)) { raise ArgumentError, "invalid meshopt vertex data" }
      channels = stride / 4
      tail = stride + (version * channels)
      stream = Stream.new(data, [tail, version.zero? ? 32 : 24].max)
      last = data.unpack("L<#{channels}", offset: data.bytesize - tail)
      modes = version.zero? ? [0] * channels : data.unpack("C#{channels}", offset: data.bytesize - channels)
      raise ArgumentError, "invalid meshopt channel mode" unless modes.all? { |mode| mode < 2 || mode & 15 == 2 }

      block = [(8192 / stride) & ~15, 256].min
      output = +"".b
      (0...count).step(block) do |first|
        size = [block, count - first].min
        groups = (size + 15) / 16
        controls = stream.bytes(channels) if version == 1
        columns = modes.each_with_index.map do |mode, channel|
          rows = Array.new(4) do |place|
            control = (controls[channel] >> (2 * place)) & 3 if controls
            case control
            when 2 then ZEROS * groups
            when 3 then stream.bytes(size)
            else row(stream, groups, control ? CONTROL_BITS[control] : OLD_BITS)
            end
          end
          words = restore(rows, size, mode, last[channel])
          last[channel] = words.last
          words
        end
        output << (channels == 1 ? columns.first : columns.transpose.flatten).pack("L<*")
      end
      stream.finish
      output
    end

    def row(stream, groups, sizes)
      modes = stream.bytes((groups + 3) / 4)
      groups.times.flat_map do |group|
        bits = sizes[(modes[group >> 2] >> (2 * (group & 3))) & 3]
        next ZEROS if bits.zero?
        next stream.bytes(16) if bits == 8

        table = CODES[bits]
        codes = stream.bytes(2 * bits).flat_map { |byte| table[byte] }
        full = (1 << bits) - 1
        codes.include?(full) ? codes.map! { |code| code == full ? stream.byte : code } : codes
      end
    end

    # Returns the four bytes of each element as one number.
    def restore(rows, size, mode, last)
      one, two, three, four = rows
      case mode
      when 0
        a, b, c, d = [last].pack("L<").bytes
        Array.new(size) do |index|
          a = (a + BYTE_DELTAS[one[index]]) & 255
          b = (b + BYTE_DELTAS[two[index]]) & 255
          c = (c + BYTE_DELTAS[three[index]]) & 255
          d = (d + BYTE_DELTAS[four[index]]) & 255
          a | (b << 8) | (c << 16) | (d << 24)
        end
      when 1
        low, high = last & 0xffff, last >> 16
        Array.new(size) do |index|
          low = (low + signed(one[index] | (two[index] << 8))) & 0xffff
          high = (high + signed(three[index] | (four[index] << 8))) & 0xffff
          low | (high << 16)
        end
      else
        turn = mode >> 4
        Array.new(size) do |index|
          delta = one[index] | (two[index] << 8) | (three[index] << 16) | (four[index] << 24)
          last ^= (delta >> turn) | ((delta << (32 - turn)) & 0xffffffff)
        end
      end
    end

    def signed(value) = value.odd? ? ~(value >> 1) : value >> 1

    def indices(data, count)
      raise ArgumentError, "invalid meshopt index data" unless data.getbyte(0) == 0xd1

      stream = Stream.new(data, 4)
      last = [0, 0]
      result = Array.new(count) do
        value = stream.varint
        last[value & 1] = (last[value & 1] + signed(value >> 1)) & 0xffffffff
      end
      stream.finish
      result
    end

    def triangles(data, count)
      raise ArgumentError, "invalid meshopt triangle data" unless data.getbyte(0) == 0xe1

      stream = Stream.new(data, 16)
      codes = stream.bytes(count)
      table = data.unpack("C16", offset: data.bytesize - 16)
      # The latest 16 edges and vertices, in rings.
      edges = Array.new(16)
      vertices = Array.new(16)
      edge = vertex = fresh = last = 0
      push = lambda do |index|
        vertices[vertex & 15] = index
        vertex += 1
      end
      recent = ->(back) { vertices[(vertex - 1 - back) & 15] || raise(ArgumentError, "meshopt triangle uses an unknown vertex") }
      follow = -> { last = (last + signed(stream.varint)) & 0xffffffff }
      unused = lambda do
        fresh = (fresh + 1) & 0xffffffff
        (fresh - 1) & 0xffffffff
      end
      result = codes.flat_map do |code|
        high, low = code >> 4, code & 15
        if high < 15
          a, b = edges[(edge - 1 - high) & 15] || raise(ArgumentError, "meshopt triangle uses an unknown edge")
          c = case low
              when 0 then unused.call
              when 13 then last = (last - 1) & 0xffffffff
              when 14 then last = (last + 1) & 0xffffffff
              when 15 then follow.call
              else recent.call(low)
              end
          push.call(c) unless low.between?(1, 12)
        else
          pair = low < 14 ? table[low] : stream.byte
          fresh = 0 if low >= 14 && pair.zero?
          a = low == 15 ? follow.call : unused.call
          # Both read the vertices as they were before this triangle.
          b, c = [pair >> 4, pair & 15].map do |place|
            case place
            when 0 then unused.call
            when 15 then follow.call
            else recent.call(place - 1)
            end
          end
          push.call(a)
          push.call(b) if [0, 15].include?(pair >> 4)
          push.call(c) if [0, 15].include?(pair & 15)
          edges[edge & 15] = [b, a]
          edge += 1
        end
        edges[edge & 15] = [c, b]
        edges[(edge + 1) & 15] = [a, c]
        edge += 2
        [a, b, c]
      end
      stream.finish
      result
    end

    def apply_filter(data, filter, stride)
      signed = stride == 4 ? "c*" : "s<*"
      case filter
      when "NONE" then data
      when "OCTAHEDRAL" then data.unpack(signed).each_slice(4).flat_map { |values| octahedral(values, stride == 4 ? 127 : 32_767) }.pack(signed)
      when "QUATERNION" then data.unpack(signed).each_slice(4).flat_map { |values| quaternion(values) }.pack(signed)
      when "EXPONENTIAL" then data.unpack("l<*").map! { |value| Math.ldexp((value & 0x7fffff) - (value & 0x800000), value >> 24) }.pack("e*")
      when "COLOR" then data.unpack(signed).each_slice(4).flat_map { |values| color(values, stride == 4 ? 255 : 65_535) }.pack(stride == 4 ? "C*" : "S<*")
      else raise ArgumentError, "invalid meshopt filter: #{filter.inspect}"
      end
    end

    def octahedral((x, y, one, rest), scale)
      one = 1 if one.zero?
      x = x.fdiv(one)
      y = y.fdiv(one)
      z = 1 - x.abs - y.abs
      if z.negative?
        x += x.negative? ? -z : z
        y += y.negative? ? -z : z
      end
      scale /= Math.sqrt((x * x) + (y * y) + (z * z))
      [(x * scale).round, (y * scale).round, (z * scale).round, rest]
    end

    # The largest of the four components is not stored.
    def quaternion((x, y, z, one))
      scale = Math.sqrt(0.5) / (one | 3)
      others = [x * scale, y * scale, z * scale]
      largest = Math.sqrt([1 - others.sum { |value| value * value }, 0].max)
      [largest, *others].map { |value| (value * 32_767).round }.rotate(-(one & 3))
    end

    def color((luma, orange, green, alpha), limit)
      luma &= limit
      alpha &= limit
      highest = [(1 << alpha.bit_length) - 1, 1].max
      alpha &= highest >> 1
      [luma + orange - green, luma + green, luma - orange - green, (alpha << 1) | (alpha & 1)].map { |value| (value * limit).fdiv(highest).round }
    end
    private_class_method :attributes, :row, :restore, :signed, :indices, :triangles, :apply_filter, :octahedral, :quaternion, :color
  end
end
