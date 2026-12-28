# frozen_string_literal: true

RSpec.describe "Simplifying models" do
  def vector(x, y, z) = Riggle::Vec3.new(x: x, y: y, z: z)
  def subtract(one, other) = one.zip(other).map { |first, second| first - second }
  def dot(one, other) = one.zip(other).sum { |first, second| first * second }
  def cross(one, other) = [one[1] * other[2] - one[2] * other[1], one[2] * other[0] - one[0] * other[2], one[0] * other[1] - one[1] * other[0]]
  def triangles(primitive) = primitive.indices.each_slice(3).map { |corners| corners.map { |corner| primitive.positions[corner].to_a } }
  def simplified(model, count) = model.simplify(count).world_primitives

  def scene(*primitives) = Riggle::Scene.new(meshes: [Riggle::Mesh.new(primitives: primitives)])

  # The points of a grid with a height for each, and its triangles.
  def grid(columns, rows)
    points = (0..rows).to_a.product((0..columns).to_a).map { |row, column| [column, row, yield(column, row)] }
    faces = (0...rows).to_a.product((0...columns).to_a).flat_map do |row, column|
      first = row * (columns + 1) + column
      [[first, first + 1, first + columns + 2], [first, first + columns + 2, first + columns + 1]]
    end
    [points, faces]
  end

  # What a move costs: the squared distances from the planes of the triangles around the point, by their size.
  # The ends of open edges also stay on the planes that stand on these edges.
  def cost(points, faces, tints, point, goal)
    double = ->(corners) { cross(subtract(points[corners[1]], points[corners[0]]), subtract(points[corners[2]], points[corners[0]])) }
    around = faces.select { |corners| corners.include?(point) }
    move = subtract(points[goal], points[point])
    surface = around.sum { |corners| double.call(corners).then { |normal| dot(normal, move)**2 / Math.sqrt(dot(normal, normal)) } }
    border = around.sum do |corners|
      corners.zip(corners.rotate).select { |edge| edge.include?(point) }.sum do |from, to|
        next 0 if faces.count { |other| ([from, to] - other).empty? } > 1

        edge = subtract(points[to], points[from])
        wall = cross(edge, double.call(corners))
        10 * dot(edge, edge) * dot(wall, move)**2 / dot(wall, wall)
      end
    end
    area = around.sum { |corners| double.call(corners).then { |normal| Math.sqrt(dot(normal, normal)) } }
    color = tints ? subtract(tints[goal], tints[point]).then { |change| 0.05**2 * dot(change, change) } : 0
    surface + border + area * (color + 1e-6 * dot(move, move))
  end

  it "takes away the point whose move changes the shape and the colors least" do
    random = Random.new(8)
    [false, true].product((1..12).to_a) do |colored, _|
      points, faces = grid(5, 4) { random.rand(-0.35..0.35) }
      points = points.map { |x, y, z| [x + random.rand(-0.2..0.2), y + random.rand(-0.2..0.2), z * (colored ? 0.1 : 1)] }
      # In the size of the ball around the box of the model, as the costs of colors are.
      low, high = points.transpose.map(&:min), points.transpose.map(&:max)
      center = low.zip(high).map { |pair| pair.sum / 2 }
      radius = Math.sqrt(dot(subtract(high, low), subtract(high, low))) / 2
      sized = points.map { |point| subtract(point, center).map { |value| value / radius } }
      tints = Array.new(points.length) { Array.new(3) { random.rand } } if colored

      prices = points.each_index.to_a.product(points.each_index.to_a).filter_map do |point, goal|
        next if point == goal || faces.none? { |corners| ([point, goal] - corners).empty? }

        [cost(sized, faces, tints, point, goal), point, goal]
      end.sort
      _, point, goal = prices.first
      small = simplified(Riggle.mesh(points, faces, colors: tints&.map { |tint| [*tint, 1.0] }), faces.length - 1).first
      wanted = faces.map { |corners| corners.map { |corner| corner == point ? goal : corner } }.select { |corners| corners.uniq.length == 3 }
      expect(triangles(small)).to match_array(wanted.map { |corners| corners.map { |corner| points[corner].map(&:to_f) } })
    end
  end

  it "keeps all values of the vertices that are left" do
    points, faces = grid(6, 6) { |column, row| Math.sin(column) * Math.cos(row) }
    count = points.length
    random = Random.new(1)
    vectors = -> { Array.new(count) { vector(random.rand, random.rand, random.rand) } }
    values = {
      positions: points.map { |point| vector(*point.map(&:to_f)) }, normals: vectors.call, uvs: Array.new(count) { |index| Riggle::Vec2.new(x: points[index][0] / 6.0, y: points[index][1] / 6.0) },
      colors: Array.new(count) { Riggle::Color.new(r: 0.5, g: random.rand, b: 0.5, a: 1.0) }, joints: Array.new(count) { |index| [index, 1, 2, 3] }, weights: Array.new(count) { |index| [0.5, index / 100.0, 0.0, 0.0] }
    }
    targets = [Riggle::MorphTarget.new(positions: vectors.call, normals: vectors.call), Riggle::MorphTarget.new(positions: vectors.call)]
    model = Riggle::Primitive.new(**values, targets: targets, indices: faces.flatten, material: Riggle::Material.new(name: "cloth"))
    small = scene(model).simplify(20).meshes.first.primitives.first

    expect(small.indices.length / 3).to be_between(19, 20)
    expect(small.indices.uniq.sort).to eq((0...small.positions.length).to_a)
    expect(small.material.name).to eq("cloth")
    kept = small.positions.map { |position| values[:positions].index(position) }
    expect(values.keys.to_h { |name| [name, small.public_send(name)] }).to eq(values.transform_values { |list| list.values_at(*kept) })
    expect(small.targets.map(&:positions)).to eq(targets.map { |target| target.positions.values_at(*kept) })
    expect(small.targets.map(&:normals)).to eq([targets.first.normals.values_at(*kept), nil])
    # The model itself stays.
    expect([model.indices.length, model.positions.length]).to eq([72 * 3, count])
  end

  it "keeps the edge between two colors and the other kinds of primitives" do
    points, faces = grid(8, 4) { 0 }
    colors = points.map { |x,| x < 4 ? [0.0, 0.0, 0.0, 1.0] : [1.0, 1.0, 1.0, 1.0] }
    sheet = Riggle.mesh(points, faces, colors: colors).world_primitives.first
    dots = Riggle::Primitive.new(positions: [vector(9.0, 9.0, 9.0)], mode: :points)
    line = Riggle::Primitive.new(positions: [vector(0.0, 0.0, 1.0), vector(1.0, 0.0, 1.0)], indices: [0, 1], mode: :lines)
    flat = Riggle::Primitive.new(positions: [vector(0.0, 0.0, 0.0), vector(1.0, 0.0, 0.0), vector(2.0, 0.0, 0.0)], indices: [0, 1, 1])
    small = scene(dots, flat, sheet, line).simplify(6).meshes.first.primitives

    expect(small.map(&:mode)).to eq(%i[points triangles lines])
    expect([small[0], small[2]].map(&:positions)).to eq([dots.positions, line.positions])
    expect(small[1].positions.length).to eq(8)
    expect(small[1].positions.map(&:to_a)).to include(*[0.0, 3.0, 8.0].product([0.0, 4.0]).map { |x, y| [x, y, 0.0] })
  end

  it "reads triangles without indices, and joins vertices at the same place" do
    points, faces = grid(4, 4) { 0 }
    # Calculated points differ in their last digits.
    loose = faces.flatten.each_with_index.map { |corner, index| vector(*points[corner].map { |value| value + (index % 3 - 1) * 1e-7 }) }
    small = simplified(scene(Riggle::Primitive.new(positions: loose)), 2).first
    expect(small.indices.length).to eq(6)
    expect(small.positions.map { |position| position.to_a.map { |value| value.round(3) } }.uniq).to match_array([0.0, 4.0].product([0.0, 4.0]).map { |x, y| [x, y, 0.0] })

    few = scene(Riggle::Primitive.new(positions: loose))
    expect(few.simplify(32).world_primitives.first.positions.length).to eq(96)
    expect(few.simplify(31).world_primitives.first.indices.length / 3).to be_between(30, 31)
  end

  it "works in any size and at any place" do
    points, faces = grid(7, 6) { |column, row| (column * 3 + row * 5) % 7 / 8.0 }
    shapes = [[1, 0], [2**-24, 0], [2**24, 0], [4, 1024]].map do |scale, shift|
      moved = points.map { |point| point.map { |value| value * scale + shift } }
      simplified(Riggle.mesh(moved, faces), 30).first.positions.map { |position| position.to_a.map { |value| (value - shift).fdiv(scale) } }
    end
    expect(shapes.uniq.length).to eq(1)
  end

  it "never turns a triangle over, and keeps the outline of a flat shape" do
    # A star with a grid of points inside, whose outline has corners to both sides.
    outline = Array.new(16) { |index| angle = Math::PI * index / 8; radius = index.even? ? 6.0 : 2.5; [Math.cos(angle) * radius, Math.sin(angle) * radius] }
    rings = [1.0, 0.7, 0.4].flat_map { |size| outline.map { |x, y| [x * size, y * size, 0.0] } } + [[0.0, 0.0, 0.0]]
    faces = (0..1).to_a.product((0..15).to_a).flat_map { |ring, side| a, b = ring * 16 + side, ring * 16 + (side + 1) % 16; [[a, b, b + 16], [a, b + 16, a + 16]] } + (0..15).map { |side| [32 + side, 32 + (side + 1) % 16, 48] }
    area = ->(corners) { cross(subtract(corners[1], corners[0]), subtract(corners[2], corners[0]))[2] / 2 }
    whole = faces.sum { |face| area.call(rings.values_at(*face)) }
    [60, 40, 25, 14].each do |count|
      areas = triangles(simplified(Riggle.mesh(rings, faces), count).first).map(&area)
      expect(areas.length).to be_between(count - 1, count)
      expect(areas).to all(be_positive)
      expect(areas.sum).to be_within(1e-9).of(whole)
    end
  end

  it "keeps the large parts of a shape and leaves out the small ones" do
    # A hill, a small bump, and a small notch in the outline that is as deep as the bump is high.
    points, faces = grid(16, 12) { |column, row| [2.5 - Math.hypot(column - 4, row - 6), 0].max + (column == 12 && row == 6 ? 0.4 : 0) }
    points[8] = [8, 0.4, 0]
    small = simplified(Riggle.mesh(points, faces), 60).first.positions.map(&:to_a)
    expect(small).to include([4.0, 6.0, 2.5], [8.0, 0.4, 0.0], [0.0, 0.0, 0.0], [16.0, 0.0, 0.0], [0.0, 12.0, 0.0], [16.0, 12.0, 0.0])
    order = 60.step(14, -2).map { |count| simplified(Riggle.mesh(points, faces), count).first.positions.map(&:to_a) }
    ends = [[12.0, 6.0, 0.4], [8.0, 0.4, 0.0], [4.0, 6.0, 2.5]].map { |point| order.index { |left| !left.include?(point) } || order.length }
    expect(ends).to eq(ends.uniq.sort)
  end

  it "stays near to the surface of a ball and keeps it closed" do
    points = (0..16).to_a.product((0..31).to_a).map { |row, column| tilt, turn = Math::PI * row / 16, Math::PI * column / 16; [Math.sin(tilt) * Math.cos(turn), Math.cos(tilt), Math.sin(tilt) * Math.sin(turn)] }
    faces = (0...16).to_a.product((0..31).to_a).map { |row, column| first, second = row * 32 + column, row * 32 + (column + 1) % 32; [first, second, second + 32, first + 32] }
    [500, 200, 100, 40].each do |count|
      small = Riggle.mesh(points, faces).simplify(count)
      corners = triangles(small.world_primitives.first)
      expect([corners.length, small.open_edges]).to eq([count, 0])
      # The triangles of a regular net lie about 5 / count below the surface.
      depth = corners.map { |triangle| 1 - Math.sqrt(dot(*[triangle.transpose.map { |values| values.sum / 3 }] * 2)) }
      expect(depth.max).to be < 25.0 / count
    end
    # A tetrahedron is the smallest closed shape.
    last = Riggle.mesh(points, faces).simplify(1)
    expect([last.world_primitives.first.indices.length / 3, last.open_edges]).to eq([4, 0])
  end
end
