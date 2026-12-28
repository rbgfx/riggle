# frozen_string_literal: true

# Encodes values as the specification of KHR_meshopt_compression describes, and checks that they come back.
RSpec.describe "Meshopt" do
  def decode(data, **options) = Riggle::Meshopt.decode(data, filter: "NONE", **options)

  def zigzag(value, bits)
    value &= (1 << bits) - 1
    value[bits - 1] == 1 ? ((~value << 1) & (1 << bits) - 1) | 1 : (value << 1) & (1 << bits) - 1
  end

  def varint(value)
    bytes = []
    loop do
      bytes << (value & 127 | (value > 127 ? 128 : 0))
      return bytes if (value >>= 7).zero?
    end
  end

  # Sixteen deltas with 0, 1, 2, 4, or 8 bits for each. The highest value of a width says that a whole byte follows.
  def group(deltas, bits)
    return [] if bits.zero?
    return deltas if bits == 8

    full = (1 << bits) - 1
    codes = deltas.map { |delta| [delta, full].min }
    packed = codes.each_slice(8 / bits).map do |part|
      part.each_with_index.sum { |code, place| code << (bits == 1 ? place : 8 - bits * (place + 1)) }
    end
    packed + deltas.select { |delta| delta >= full }
  end

  # The bytes of each element become columns. In version 1, each column names its set of widths, and four columns share a kind of delta.
  def encode(version, elements, stride, modes: [0] * (stride / 4), widths: :best, controls: nil)
    last = elements.first
    size = [8192 / stride / 16 * 16, 256].min
    body = elements.each_slice(size).flat_map do |block|
      rows = [last, *block].each_cons(2).map do |before, now|
        modes.each_with_index.flat_map do |mode, channel|
          one, other = [now, before].map { |bytes| bytes[channel * 4, 4].pack("C4").unpack1("L<") }
          case mode & 15
          when 0 then 4.times.map { |place| zigzag((one >> 8 * place & 255) - (other >> 8 * place & 255), 8) }
          when 1 then [0, 16].map { |shift| zigzag((one >> shift & 0xffff) - (other >> shift & 0xffff), 16) }.pack("S<2").bytes
          else
            changed = one ^ other
            turn = mode >> 4
            [(changed << turn | changed >> (32 - turn)) & 0xffffffff].pack("L<").bytes
          end
        end
      end
      last = block.last
      columns = rows.transpose.each_with_index.map do |column, place|
        control = controls ? controls[place % controls.length] : 0
        next [2, []] if version == 1 && column.all?(&:zero?)
        next [3, column] if control == 3

        sets = version.zero? ? [0, 2, 4, 8] : [[0, 1, 2, 4], [1, 2, 4, 8]][control]
        groups = (column + [0] * (-column.length % 16)).each_slice(16).map do |deltas|
          sets.each_index.map { |index| [index, sets[index]] }.reject { |_, bits| bits.zero? && deltas.any?(&:positive?) }.map { |index, bits| [index, group(deltas, bits)] }.min_by { |_, bytes| bytes.length }
        end
        heads = groups.map(&:first).each_slice(4).map { |part| part.each_with_index.sum { |index, place| index << 2 * place } }
        [control, heads + groups.flat_map(&:last)]
      end
      kinds = columns.map(&:first).each_slice(4).map { |part| part.each_with_index.sum { |control, place| control << 2 * place } }
      (version == 1 ? kinds : []) + columns.flat_map(&:last)
    end
    tail = elements.first + (version == 1 ? modes : [])
    padding = [0] * [(version.zero? ? 32 : 24) - tail.length, 0].max
    ([0xa0 | version] + body + padding + tail).pack("C*")
  end

  it "decodes attributes of any size and number" do
    random = Random.new(5)
    [[1, 4], [15, 4], [16, 8], [17, 12], [256, 4], [257, 4], [300, 32], [130, 64], [40, 256], [500, 36], [0, 4]].each do |count, stride|
      # Some columns hardly change, and others are random.
      spread = Array.new(stride) { [0, 1, 2, 5, 20, 255].sample(random: random) }
      element = Array.new(stride) { random.rand(256) }
      elements = Array.new([count, 1].max) { element = element.zip(spread).map { |value, most| (value + random.rand(-most..most)) & 255 } }
      wanted = elements.first(count).flatten.pack("C*")
      next expect(decode([0xa0, *[0] * 32].pack("C*"), mode: "ATTRIBUTES", count: 0, stride: 4)).to eq("") if count.zero?

      expect(decode(encode(0, elements, stride), mode: "ATTRIBUTES", count: count, stride: stride)).to eq(wanted)
      kinds = [0, 1, 2, 0x12, 0x82, 0xf2]
      modes = Array.new(stride / 4) { |channel| kinds[channel % kinds.length] }
      [[0], [1], [3], [0, 1, 3, 1]].each do |controls|
        kinds.each_index do |turn|
          next if turn.positive? && count > 40

          data = encode(1, elements, stride, modes: modes.map.with_index { |_, channel| kinds[(channel + turn) % kinds.length] }, controls: controls)
          expect(decode(data, mode: "ATTRIBUTES", count: count, stride: stride)).to eq(wanted)
        end
      end
    end
  end

  it "decodes indices in any order" do
    random = Random.new(6)
    indices = [0, 1, 2, 5, 4, 3, 100_000, 100_001, 7, 0xffffffff, 0, 100_003] + Array.new(50) { random.rand(1 << 32) }
    last = [0, 0]
    # Each index names which of the last two values it is counted from.
    body = indices.flat_map do |index|
      use = last.map { |value| (index - value).abs }.each_with_index.min.last
      delta = (index - last[use] + (1 << 31)) % (1 << 32) - (1 << 31)
      last[use] = index
      varint((zigzag(delta, 32) << 1) & 0x1ffffffff | use)
    end
    small = indices.first(6)
    data = ->(length) { [0xd1, *body.first(length), 0, 0, 0, 0].pack("C*") }
    expect(decode(data.call(6), mode: "INDICES", count: 6, stride: 2).unpack("S<*")).to eq(small)
    expect(decode(data.call(6), mode: "INDICES", count: 6, stride: 4).unpack("L<*")).to eq(small)
    # Differences up to 2**30 fit, and take five bytes.
    far = [(1 << 30) - 1, 1, 1 << 29, 0]
    codes = [0, *far].each_cons(2).flat_map { |before, now| varint(zigzag(now - before, 32) << 1) }
    expect(codes.length).to eq(20)
    expect(decode([0xd1, *codes, 0, 0, 0, 0].pack("C*"), mode: "INDICES", count: 4, stride: 4).unpack("L<*")).to eq(far)
    expect { decode(data.call(6), mode: "INDICES", count: 5, stride: 4) }.to raise_error(ArgumentError, "meshopt data is longer than its count")
    expect { decode(data.call(6), mode: "INDICES", count: 7, stride: 4) }.to raise_error(ArgumentError, "meshopt data is truncated")
    expect { decode([0xd1, *[128] * 5, 0, 0, 0, 0, 0].pack("C*"), mode: "INDICES", count: 1, stride: 4) }.to raise_error(ArgumentError, "meshopt data holds an invalid number")
  end

  # Follows the specification with the latest 16 edges and vertices.
  def encode_triangles(triangles)
    table = [0x00, 0x76, 0x87, 0x56, 0x67, 0x78, 0xa9, 0x86, 0x65, 0x89, 0x68, 0x98, 0x01, 0x69, 0, 0]
    edges, vertices, codes, rest = [], [], [], []
    fresh = last = 0
    follow = lambda do |index|
      rest.concat(varint(zigzag(index - last, 32)))
      last = index
    end
    push = ->(index) { vertices = [index, *vertices].first(16) }
    triangles.each do |triangle|
      high, turned = edges.first(15).each_with_index.filter_map do |edge, place|
        rotation = 3.times.map { |turn| triangle.rotate(turn) }.find { |corners| corners.first(2) == edge }
        [place, rotation] if rotation
      end.first
      if high
        a, b, c = turned
        known = vertices.index(c)
        low = if c == fresh then 0
              elsif known&.between?(1, 12) then known
              elsif c == last - 1 then 13
              elsif c == last + 1 then 14
              else 15
              end
        fresh += 1 if low.zero?
        last = c if [13, 14].include?(low)
        follow.call(c) if low == 15
        push.call(c) unless low.between?(1, 12)
        codes << (high << 4 | low)
      else
        a, b, c = triangle
        fresh = 0 if triangle == [0, 1, 2]
        first = a == fresh
        fresh += 1 if first
        places = [b, c].map do |index|
          if index == fresh
            fresh += 1
            next 0
          end
          known = vertices.first(14).index(index)
          known ? known + 1 : 15
        end
        pair = places[0] << 4 | places[1]
        if triangle != [0, 1, 2] && first && (low = table.first(14).index(pair))
          codes << (0xf0 | low)
        else
          codes << (first ? 0xfe : 0xff)
          rest << pair
          raise "a pair of zeros starts the count of vertices again" if pair.zero? && triangle != [0, 1, 2]

          follow.call(a) unless first
        end
        follow.call(b) if places[0] == 15
        follow.call(c) if places[1] == 15
        push.call(a)
        push.call(b) if [0, 15].include?(places[0])
        push.call(c) if [0, 15].include?(places[1])
        edges = [[b, a], *edges]
      end
      edges = [[a, c], [c, b], *edges].first(16)
    end
    [0xe1, *codes, *rest, *table].pack("C*")
  end

  it "decodes triangles that share edges and vertices in any order" do
    random = Random.new(7)
    size = 9
    grid = (0...size - 1).to_a.product((0...size - 1).to_a).flat_map { |row, column| first = row * size + column; [[first, first + size, first + 1], [first + 1, first + size, first + size + 1]] }
    # In rows, in a random order, turned, and with vertices far apart.
    lists = [grid, grid.shuffle(random: random), grid.map { |triangle| triangle.rotate(random.rand(3)) }, grid.map { |triangle| triangle.map { |index| index * 1000 + 70_000 } },
             grid.first(40).flat_map { |triangle| [triangle, triangle.reverse] }, Array.new(120) { Array.new(3) { random.rand(40) } }, [[0, 1, 2], [3, 4, 5], [0, 1, 2], [2, 1, 3], [5, 4, 3], [4, 3, 6]]]
    lists.each do |list|
      codes = encode_triangles(list)
      expect(decode(codes, mode: "TRIANGLES", count: list.length * 3, stride: 4).unpack("L<*").each_slice(3).map { |corners| 3.times.map { |turn| corners.rotate(turn) }.min }).to eq(list.map { |corners| 3.times.map { |turn| corners.rotate(turn) }.min })
    end
    codes = encode_triangles(grid)
    expect(decode(codes, mode: "TRIANGLES", count: grid.length * 3, stride: 2).unpack("S<*").each_slice(3).map(&:sort)).to eq(grid.map(&:sort))
    expect { decode([0xe1, 0x10, *[0] * 16].pack("C*"), mode: "TRIANGLES", count: 3, stride: 2) }.to raise_error(ArgumentError, "meshopt triangle uses an unknown edge")
    expect { decode([0xe1, 0xfe, 0x20, *[0] * 16].pack("C*"), mode: "TRIANGLES", count: 3, stride: 2) }.to raise_error(ArgumentError, "meshopt triangle uses an unknown vertex")
    expect { decode([0xe1, 0xf0, 0, *[0] * 16].pack("C*"), mode: "TRIANGLES", count: 3, stride: 2) }.to raise_error(ArgumentError, "meshopt data is longer than its count")
  end

  it "decodes every code of a triangle" do
    table = [0, 0x76, 0x12, 0x21, *[0] * 12]
    run = ->(codes, *rest) { decode([0xe1, *codes, *rest, *table].pack("C*"), mode: "TRIANGLES", count: codes.length * 3, stride: 4).unpack("L<*").each_slice(3).to_a }
    # 0xf0 takes three new vertices. The high half of the others names an edge: the newest is 0.
    expect(run.call([0xf0, 0x00])).to eq([[0, 1, 2], [0, 2, 3]])
    # 13 and 14 go one down and up from the last index that is written out, which 15 does.
    expect(run.call([0xf0, 0x0f, 0x0d, 0x0d, 0x0e], *varint(zigzag(50, 32))).map(&:last)).to eq([2, 50, 49, 48, 49])
    expect(run.call([0xf0, 0x0d, 0x0e, 0x0e]).map(&:last)).to eq([2, 0xffffffff, 0, 1])
    # 1 to 12 name a vertex. Those that 13, 14, and 15 bring count as new ones, and those that are named do not.
    long = [0xf0, *[0x00] * 12]
    expect((1..12).map { |back| run.call([*long, back]).last.last }).to eq((2..13).map { |back| 15 - back })
    expect(run.call([*long, 0x0c, 0x0c]).last(2).map(&:last)).to eq([2, 2])
    expect(run.call([0xf0, 0x0f, 0x0d, 0x0e, 0x01, 0x02, 0x03], *varint(zigzag(50, 32))).map(&:last)).to eq([2, 50, 49, 50, 49, 50, 2])
    # 0xfd reads its pair from the table, and 0xfe from the data, where 0 starts the new vertices again.
    table[13] = 0
    expect(run.call([0xf0, 0xfd])).to eq([[0, 1, 2], [3, 4, 5]])
    expect(run.call([0xf0, 0xfe], 0)).to eq([[0, 1, 2], [0, 1, 2]])
    expect(run.call([0xf0, 0xf2, 0xf3])).to eq([[0, 1, 2], [3, 2, 1], [4, 2, 3]])
    expect(run.call([0xf0, 0xff], 0xf0, *varint(zigzag(9, 32)), *varint(zigzag(-2, 32)))).to eq([[0, 1, 2], [9, 7, 3]])
  end

  it "keeps the exact numbers of the filters" do
    decoded = ->(values, code, filter, back = code) { bytes = values.pack(code).bytes; Riggle::Meshopt.decode(encode(0, [bytes], bytes.length), mode: "ATTRIBUTES", count: 1, stride: bytes.length, filter: filter).unpack(back) }
    expect([[127, 0], [0, 127], [-127, 0], [0, 0]].map { |x, y| decoded.call([x, y, 127, 9], "c4", "OCTAHEDRAL") }).to eq([[127, 0, 0, 9], [0, 127, 0, 9], [-127, 0, 0, 9], [0, 0, 127, 9]])
    # A one of zero counts as 1.
    expect(decoded.call([0, 0, 0, 9], "c4", "OCTAHEDRAL")).to eq([0, 0, 127, 9])
    expect(decoded.call([1, 0, 0, 9], "s<4", "OCTAHEDRAL")).to eq([32_767, 0, 0, 9])
    # Without the others, the largest component is 1, and rounding does not make it less than 0.
    expect((0..3).map { |place| decoded.call([0, 0, 0, 1020 | place], "s<4", "QUATERNION") }).to eq((0..3).map { |place| ([32_767, 0, 0, 0]).rotate(-place) })
    expect(decoded.call([1023, 1023, 1023, 1020], "s<4", "QUATERNION")).to eq([0, 23_170, 23_170, 23_170])
    # The highest bit of the alpha tells how many bits the channels have.
    { [0x1f, 0, 0, 0x1f] => [255, 255, 255, 255], [10, 0, 0, 0x10] => [82, 82, 82, 0], [10, 3, 2, 0x18] => [90, 99, 41, 132], [200, 0, 0, 0xff] => [200, 200, 200, 255], [1, 0, 0, 0] => [255, 255, 255, 0] }.each do |stored, wanted|
      expect(decoded.call(stored, "C4", "COLOR")).to eq(wanted)
    end
    expect(decoded.call([0x8000, 0, 0, 0xffff], "S<4", "COLOR")).to eq([0x8000, 0x8000, 0x8000, 0xffff])
  end

  it "undoes the filters" do
    filtered = ->(values, code, filter) { elements = values.map { |value| value.pack(code).bytes }; Riggle::Meshopt.decode(encode(0, elements, elements.first.length), mode: "ATTRIBUTES", count: values.length, stride: elements.first.length, filter: filter) }
    # An octahedron is a sphere that is folded onto a square. The third number says what one is.
    directions = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 0, 0], [0, 0, -1], [2, -3, 6], [-2, 3, -6], [-6, -2, -3], [1, 1, -1]].map { |direction| direction.map { |value| value / Math.sqrt(direction.sum { |one| one * one }) } }
    [["c4", 127, 100], ["s<4", 32_767, 32_767], ["s<4", 32_767, 1000]].each do |code, limit, one|
      folded = directions.map do |x, y, z|
        sum = x.abs + y.abs + z.abs
        u, v = x / sum, y / sum
        u, v = (1 - v.abs) * (x.negative? ? -1 : 1), (1 - u.abs) * (y.negative? ? -1 : 1) if z.negative?
        [(u * one).round, (v * one).round, one, 5]
      end
      back = filtered.call(folded, code, "OCTAHEDRAL").unpack(code[0..-2] + "*").each_slice(4).to_a
      back.zip(directions).each do |(x, y, z, rest), direction|
        expect([x, y, z].zip(direction).map { |value, wanted| (value - wanted * limit).abs }.max).to be <= limit * 1.5 / one + 1
        expect(Math.sqrt(x * x + y * y + z * z)).to be_within(1.5).of(limit)
        expect(rest).to eq(5)
      end
    end
    # The largest number of a quaternion is left out, and the last two bits say which one it is.
    turns = [[0.8, 0.4, 0.4, 0.2], [0.1, 0.7, -0.5, 0.5], [0.5, -0.5, 0.5, 0.5], [0.1, 0.1, 0.1, 0.9849]]
    stored = turns.each_with_index.map do |turn, place|
      others = [1, 2, 3].map { |step| turn[(place + step) % 4] }
      [*others.map { |value| (value * Math.sqrt(2) * 1023).round }, 1020 | place]
    end
    filtered.call(stored, "s<4", "QUATERNION").unpack("s<*").each_slice(4).zip(turns) { |turn, wanted| expect(turn).to match(wanted.map { |value| be_within(40).of(value * 32_767) }) }
    # A number is its first 24 bits times a power of two.
    parts = [[3, -1], [-3, 2], [0x7fffff, 0], [-0x800000, -20], [0, 0], [5, 100], [-1, -100]]
    expect(filtered.call(parts.map { |value, power| [(value & 0xffffff) | (power & 255) << 24] }, "L<", "EXPONENTIAL").unpack("e*")).to eq(parts.map { |value, power| [value * 2.0**power].pack("e").unpack1("e") })
    # A color is stored as its brightness and two differences.
    [["C4", 255, 8], ["S<4", 65_535, 12]].each do |code, limit, bits|
      steps = (1 << bits) - 1
      colors = [[1, 0, 0, 1], [0, 1, 0, 0], [0.25, 0.5, 0.75, 0.5], [1, 1, 1, 0.2]]
      stored = colors.map do |color|
        red, green, blue, alpha = color.map { |value| (value * steps).round }
        orange = ((red - blue) / 2.0).truncate
        middle = blue + orange
        half = ((green - middle) / 2.0).truncate
        [middle + half, orange, half, (alpha >> 1) | 1 << (bits - 1)].map { |value| value & limit }
      end
      filtered.call(stored, code, "COLOR").unpack(code[0..-2] + "*").each_slice(4).zip(colors) { |color, wanted| expect(color).to match(wanted.map { |value| be_within(limit * 2.6 / steps).of(value * limit) }) }
    end
  end

  it "explains data that it cannot read" do
    valid = encode(0, [[1, 2, 3, 4]] * 3, 4)
    options = { mode: "ATTRIBUTES", count: 3, stride: 4 }
    expect(decode(valid, **options)).to eq([1, 2, 3, 4].pack("C*") * 3)
    { { count: -1 } => "invalid meshopt count or stride", { count: 1.5 } => "invalid meshopt count or stride", { stride: 0 } => "invalid meshopt count or stride", { stride: nil } => "invalid meshopt count or stride",
      { stride: 6 } => "invalid meshopt stride: 6", { stride: 260 } => "invalid meshopt stride: 260", { mode: "TRIANGLES", stride: 3 } => "invalid meshopt stride: 3", { mode: "INDICES", stride: 8 } => "invalid meshopt stride: 8",
      { mode: "TRIANGLES", count: 4, stride: 2 } => "invalid meshopt count or filter", { mode: "INDICES", stride: 2, filter: "COLOR" } => "invalid meshopt count or filter", { mode: nil } => "invalid meshopt mode: nil",
      { filter: "OCTAHEDRAL", stride: 12 } => "invalid meshopt stride: 12", { filter: "QUATERNION" } => "invalid meshopt stride: 4", { filter: "COLOR", stride: 16 } => "invalid meshopt stride: 16", { filter: "OTHER" } => 'invalid meshopt filter: "OTHER"',
      { mode: "INDICES" } => "invalid meshopt index data", { mode: "TRIANGLES" } => "invalid meshopt triangle data" }.each do |change, message|
      expect { Riggle::Meshopt.decode(valid, **options, **change) }.to raise_error(ArgumentError, message)
    end
    { valid.sub(/\A./n, "\xa2".b) => "invalid meshopt vertex data", valid[0, 32] => "meshopt data is truncated", valid[0, 34] => "meshopt data is truncated", "#{valid}\0".b => "meshopt data is longer than its count" }.each do |data, message|
      expect { decode(data, **options) }.to raise_error(ArgumentError, message)
    end
    # The table and the first element stand at the end of the data, and belong to no other part.
    [["INDICES", [0xd1, 0, 0, 0]], ["TRIANGLES", [0xe1, *[0] * 15]], ["TRIANGLES", [0xe1, *[0] * 16], 9]].each do |mode, bytes, count = 0|
      expect { decode(bytes.pack("C*"), mode: mode, count: count, stride: 4) }.to raise_error(ArgumentError, "meshopt data is truncated")
    end
    expect { decode(encode(1, [[1, 2, 3, 4]] * 3, 4)[0..-2] + "\x03", **options) }.to raise_error(ArgumentError, "invalid meshopt channel mode")
  end
end
