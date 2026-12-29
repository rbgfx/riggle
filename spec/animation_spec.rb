# frozen_string_literal: true

RSpec.describe "Moving models" do
  def vec(x, y, z) = Riggle::Vec3.new(x: x, y: y, z: z)

  def quat(axis, angle)
    x, y, z = axis.map { |value| value * Math.sin(angle / 2.0) / Math.sqrt(axis.sum { |one| one * one }) }
    Riggle::Quat.new(x: x, y: y, z: z, w: Math.cos(angle / 2.0))
  end

  # Turns a vector around an axis with the formula of Rodrigues.
  def turn(vector, axis, angle)
    length = Math.sqrt(axis.sum { |value| value * value })
    x, y, z = axis.map { |value| value / length }
    a, b, c = vector
    along = (x * a + y * b + z * c) * (1 - Math.cos(angle))
    side = [y * c - z * b, z * a - x * c, x * b - y * a]
    vector.zip(side, [x, y, z]).map { |value, across, part| value * Math.cos(angle) + across * Math.sin(angle) + part * along }
  end

  def close(values) = match(values.map { |value| be_within(1e-9).of(value) })

  def scene_of(matrices) = Riggle::Scene.new(nodes: matrices.map { |matrix| Riggle::Node.new(matrix: matrix) })

  def rows(matrix) = matrix.values.each_slice(4).to_a

  # A matrix that is made of 16 different numbers.
  let(:odd) { Riggle::Mat4.new([2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53]) }
  let(:turns) { [[[1, 2, 3], 0.7], [[1, 0.2, -0.1], 3.0], [[0.1, -1, 0.3], 3.1], [[-0.2, 0.1, 1], 2.9], [[-3, 1, 1], 2.5], [[0, 0, 1], Math::PI], [[1, 1, 0], -1.2]] }

  it "calculates with vectors, colors, and quaternions" do
    one, two = vec(1, 2, 3), vec(5, 7, 11)
    expect([one + two, two - one, one * 3, one.cross(two)].map(&:to_a)).to eq([[6, 9, 14], [4, 5, 8], [3, 6, 9], [1, 4, -3]])
    expect(one.dot(two)).to eq(52)
    expect(vec(2, 3, 6).normalize.to_a).to close([2 / 7.0, 3 / 7.0, 6 / 7.0])
    expect(vec(0, 0, 0).normalize.to_a).to eq([0, 0, 0])
    expect(Riggle::Quat.new(x: 1, y: 2, z: 4, w: 10).normalize.to_a).to close([1, 2, 4, 10].map { |value| value / 11.0 })
    expect(Riggle::Quat.new(x: 0, y: 0, z: 0, w: 0).normalize.to_a).to eq([0, 0, 0, 0])
    expect([Riggle::Vec2.new(x: 1, y: 2), Riggle::Color.new(r: 1, g: 2, b: 3, a: 4)].map(&:to_a)).to eq([[1, 2], [1, 2, 3, 4]])
    expect([Riggle::Vec2.new, Riggle::Vec3.new, Riggle::Color.new].map(&:to_a)).to eq([[nil] * 2, [nil] * 3, [nil] * 4])
  end

  it "multiplies matrices and moves points with them" do
    other = Riggle::Mat4.new((1..16).map { |value| value * value })
    product = rows(odd).map { |row| rows(other).transpose.map { |column| row.zip(column).sum { |a, b| a * b } } }
    expect(rows(odd * other)).to eq(product)
    expect([odd[0, 1], odd[1, 0], odd[3, 2]]).to eq([3, 11, 47])
    x, y, z, w = rows(odd).map { |row| row.zip([1, 2, 3, 1]).sum { |a, b| a * b } }
    expect(odd.transform(vec(1, 2, 3)).to_a).to close([x / w, y / w, z / w])
    expect(Riggle::Mat4.identity.transform(vec(1, 2, 3)).to_a).to eq([1, 2, 3])
    expect { Riggle::Mat4.new([1] * 15) }.to raise_error(ArgumentError, "Mat4 needs 16 values")
  end

  it "scales, turns, and moves a node in this order" do
    turns.each do |axis, angle|
      node = Riggle::Node.new(translation: vec(4, -5, 6), rotation: quat(axis, angle), scale: vec(2, 3, 0.5))
      scene = Riggle::Scene.new(nodes: [node])
      [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, -2, 3]].each do |point|
        wanted = turn(point.zip([2, 3, 0.5]).map { |a, b| a * b }, axis, angle).zip([4, -5, 6]).map(&:sum)
        expect(scene.world_matrix(0).transform(vec(*point)).to_a).to close(wanted)
      end
    end
    expect(Riggle::Scene.new(nodes: [Riggle::Node.new]).world_matrix(0).values).to eq(Riggle::Mat4.identity.values)
  end

  it "turns by an even amount between two rotations, the short way" do
    axis = [1, -2, 0.5]
    [[0.2, 1.4], [0.2, 0.21], [1, 1], [-1, 2]].each do |from, to|
      [0, 0.25, 0.5, 0.9, 1].each do |amount|
        [1, -3].each do |sign|
          # A quaternion with the opposite sign, or another length, is the same rotation.
          last = Riggle::Quat.new(**%i[x y z w].zip(quat(axis, to).to_a.map { |value| value * sign }).to_h)
          result = Riggle::Quat.slerp(quat(axis, from), last, amount)
          expect(result.to_a).to match(quat(axis, from + (to - from) * amount).to_a.map { |value| be_within(1e-7).of(value) })
          channel = Riggle::Channel.new(node_index: 0, path: "rotation", times: [2.0, 6.0], values: [quat(axis, from).to_a, last.to_a])
          expect(channel.sample(2 + 4 * amount)).to close(amount == 1 ? last.to_a : result.to_a)
        end
      end
    end
  end

  it "follows a cubic spline with its tangents" do
    keys = [1.0, 3.0, 7.0]
    # Tangents before, value, and tangents after each key.
    values = [[[9, 9], [1, 2], [0.5, -1]], [[2, 0.25], [4, -3], [-1, 3]], [[-2, 5], [0, 6], [9, 9]]].flatten(1)
    channel = Riggle::Channel.new(node_index: 0, path: :translation, times: keys, values: values, interpolation: "CUBICSPLINE")
    # The values and the slopes at both ends determine the four numbers of each cubic.
    curve = lambda do |time|
      index = time < 3 ? 0 : 1
      start, span = keys[index], keys[index + 1] - keys[index]
      [0, 1].map do |part|
        first, slope, last_slope, last = [values[index * 3 + 1], values[index * 3 + 2], values[index * 3 + 3], values[index * 3 + 4]].map { |value| value[part] }
        slope *= span
        last_slope *= span
        cube = 2 * first - 2 * last + slope + last_slope
        square = last - first - slope - cube
        t = (time - start) / span
        ((cube * t + square) * t + slope) * t + first
      end
    end
    [1.5, 2.0, 2.9, 3.0, 3.5, 5.0, 6.5].each { |time| expect(channel.sample(time)).to close(curve.call(time)) }
    expect([0, 1, 7, 9].map { |time| channel.sample(time) }).to eq([[1, 2], [1, 2], [0, 6], [0, 6]])
  end

  it "keeps splined rotations at length one, and nothing else" do
    zero = [0.0] * 4
    spline = ->(path, first, second) { Riggle::Channel.new(node_index: 0, path: path, times: [0.0, 1.0], values: [zero, first, zero, zero, second, zero], interpolation: "CUBICSPLINE").sample(0.5) }
    first, second = quat([0, 0, 1], 0).to_a, quat([0, 0, 1], 2.0).to_a
    expect(spline.call(:rotation, first, second)).to close(quat([0, 0, 1], 1.0).to_a)
    expect(spline.call(:weights, first, second)).to close(first.zip(second).map { |pair| pair.sum / 2 })
    expect(spline.call(:rotation, first, first.map(&:-@))).to eq(zero)
    expect(Riggle::Channel.new(node_index: 0, path: :weights, times: [0.0, 1.0], values: [[0.0] * 4, [1.0, 2.0, 3.0, 4.0]]).sample(0.5)).to eq([0.5, 1.0, 1.5, 2.0])
  end

  it "holds the keys of a stepped channel, and the ends of every channel" do
    build = ->(times, values, **options) { Riggle::Channel.new(node_index: 0, path: :scale, times: times, values: values, **options) }
    steps = build.call([1.0, 2.0, 4.0], [[1], [2], [3]], interpolation: "STEP")
    expect([0, 1, 1.9, 2, 3.9, 4, 5].map { |time| steps.sample(time).first }).to eq([1, 1, 1, 2, 2, 3, 3])
    line = build.call([1.0, 2.0, 4.0], [[1.0], [2.0], [6.0]])
    expect([0, 1, 1.25, 2, 3, 4, 5].map { |time| line.sample(time).first }).to eq([1, 1, 1.25, 2, 4, 6, 6])
    expect([4.0, 5.25, 7.0].map { |time| line.sample(time, loop: true).first }).to eq([1, 1.25, 4])
    expect(line.sample(5.25).first).to eq(6)
    # Two keys at the same time are a jump.
    jump = build.call([0.0, 1.0, 1.0, 2.0], [[0.0], [1.0], [5.0], [6.0]])
    expect([0.5, 1.0, 1.5].map { |time| jump.sample(time).first }).to eq([0.5, 5, 5.5])
    expect(build.call([], [[7]]).sample(3)).to eq([7])
    expect(build.call([0.0], [[7]]).sample(3, loop: true)).to eq([7])
    expect { build.call([0.0, 1.0], [[0], [1]], interpolation: "BEZIER").sample(0.5) }.to raise_error(Riggle::UnsupportedError, "unsupported interpolation: BEZIER")
  end

  it "samples all channels of a clip by node" do
    channel = ->(node, path, last) { Riggle::Channel.new(node_index: node, path: path, times: [0.0, last], values: [[0.0], [last]]) }
    clip = Riggle::Animation.new(name: "wave", channels: [channel.call(0, "scale", 2.0), channel.call(0, "weights", 4.0), channel.call(3, "scale", 1.0)])
    expect([clip.name, clip.duration, clip.channels.length]).to eq(["wave", 4.0, 3])
    expect(clip.sample(3)).to eq(0 => { scale: [2.0], weights: [3.0] }, 3 => { scale: [1.0] })
    expect(clip.sample(4.5, loop: true)).to eq(0 => { scale: [0.5], weights: [0.5] }, 3 => { scale: [0.5] })
    still = Riggle::Animation.new(name: nil, channels: [])
    expect([still.duration, still.sample(3, loop: true)]).to eq([0.0, {}])
  end

  it "moves a skin like the joint that holds it, with both methods" do
    points = [[1, 2, 3], [-4, 0.5, 2]]
    normals = [[2 / 7.0, 3 / 7.0, 6 / 7.0], [0, -0.6, 0.8]]
    primitive = Riggle::Primitive.new(positions: points.map { |point| vec(*point) }, normals: normals.map { |normal| vec(*normal) }, joints: [[1, 0], [0, 1]], weights: [[1.0, 0.0], [0.0, 1.0]])
    turns.each do |axis, angle|
      bind = Riggle::Mat4.trs(vec(1, 2, -3), quat([1, 1, 2], 0.4), vec(1, 1, 1))
      scene = Riggle::Scene.new(nodes: [Riggle::Node.new, Riggle::Node.new(rotation: quat(axis, angle), translation: vec(7, 8, 9))])
      skin = Riggle::Skin.new(joints: [0, 1], inverse_bind_matrices: [Riggle::Mat4.identity, bind])
      moved = points.map { |point| turn(turn(point, [1, 1, 2], 0.4).zip([1, 2, -3]).map(&:sum), axis, angle).zip([7, 8, 9]).map(&:sum) }
      turned = normals.map { |normal| turn(turn(normal, [1, 1, 2], 0.4), axis, angle) }
      [:lbs, :dqs, "dqs"].each do |method|
        expect(Riggle::Skinning.apply(primitive, skin, scene, method: method).map(&:to_a)).to match(moved.map { |point| close(point) })
        expect(Riggle::Skinning.apply_normals(primitive, skin, scene, method: method).map(&:to_a)).to match(turned.map { |normal| close(normal) })
      end
    end
  end

  it "blends moves with dual quaternions without losing volume" do
    # Around one axis, a dual quaternion is two complex numbers: the turn, and the shift across the axis. The shift along the axis is a mean.
    moves = [[0.3, 2 + 1i], [2.1, -1 + 4i], [2.9, 0.5 - 2i]]
    weights = [0.2, 0.5, 0.3]
    point, height = 1.5 - 0.5i, 2.5
    real = moves.zip(weights).sum { |(angle, _), weight| Complex.polar(weight, angle / 2) }
    dual = moves.zip(weights).sum { |(angle, shift), weight| shift * Complex.polar(weight, -angle / 2) / 2 }
    placed = (real * real * point + 2 * dual * real) / real.abs2
    normal = real * real / real.abs2
    # The same on each axis.
    [0, 1, 2].each do |axis|
      place = ->(across, along) { [across.real, across.imaginary, along].rotate(axis) }
      nodes = moves.map { |angle, shift| Riggle::Node.new(rotation: quat(place.call(0i, 1), angle), translation: vec(*place.call(shift, 0))) }
      primitive = Riggle::Primitive.new(positions: [vec(*place.call(point, height))], normals: [vec(*place.call(1 + 0i, 0))], joints: [[0, 1, 2]], weights: [weights])
      scene = Riggle::Scene.new(nodes: nodes)
      skin = Riggle::Skin.new(joints: [0, 1, 2])
      expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to close(place.call(placed, height))
      expect(Riggle::Skinning.apply_normals(primitive, skin, scene, method: :dqs).first.to_a).to close(place.call(normal, 0))
      # Two opposite quaternions are the same turn, so a turn of 350 degrees is one of -10.
      near = Riggle::Scene.new(nodes: [0.0, 350 * Math::PI / 180].map { |angle| Riggle::Node.new(rotation: quat(place.call(0i, 1), angle)) })
      half = primitive.dup.tap { |copy| copy.joints, copy.weights = [[0, 1]], [[0.5, 0.5]] }
      expect(Riggle::Skinning.apply(half, Riggle::Skin.new(joints: [0, 1]), near, method: :dqs).first.to_a).to close(place.call(point * Complex.polar(1, -5 * Math::PI / 180), height))
    end
  end

  it "takes half turns around any axis into dual quaternions" do
    # The rows of each turn have only whole numbers, and all but those around x, y, and z have a tie on the diagonal.
    turns = [[1, 0, 0, 0, -1, 0, 0, 0, -1], [-1, 0, 0, 0, 1, 0, 0, 0, -1], [-1, 0, 0, 0, -1, 0, 0, 0, 1],
             [0, 1, 0, 1, 0, 0, 0, 0, -1], [0, 0, 1, 0, -1, 0, 1, 0, 0], [-1, 0, 0, 0, 0, 1, 0, 1, 0], [0, -1, 0, -1, 0, 0, 0, 0, -1]]
    turns.each do |turn|
      rows = turn.map(&:to_f).each_slice(3).to_a
      matrix = Riggle::Mat4.new([*rows.flat_map { |row| [*row, 5.0] }, 0.0, 0.0, 0.0, 1.0])
      primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 1.0, y: 2.0, z: 3.0)], joints: [[0, 0, 0, 0]], weights: [[1.0, 0.0, 0.0, 0.0]])
      skin = Riggle::Skin.new(joints: [0])
      scene = Riggle::Scene.new(nodes: [Riggle::Node.new(matrix: matrix)])
      point = Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a
      expect(point.zip(rows.map { |x, y, z| x + 2 * y + 3 * z + 5 }).map { |one, other| (one - other).abs }.max).to be < 1e-9, turn.inspect
    end
  end

  it "blends turns around different axes with dual quaternions" do
    random = Random.new(4)
    times = ->(a, b) { [a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1], a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0], a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3], a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]] }
    skin = Riggle::Skin.new(joints: [0, 1, 2])
    40.times do
      axes = Array.new(3) { Array.new(3) { random.rand(-1.0..1.0) } }
      angles = Array.new(3) { random.rand(-Math::PI..Math::PI) }
      shifts = Array.new(3) { Array.new(3) { random.rand(-5.0..5.0) } }
      weights = [0.2, 0.3, 0.5].shuffle(random: random)
      real = [0.0] * 4
      dual = [0.0] * 4
      first = nil
      axes.zip(angles, shifts, weights) do |axis, angle, shift, weight|
        # The matrix of a node gives this quaternion back with either sign.
        turn = quat(axis, angle).to_a
        first ||= turn
        weight = -weight if first.zip(turn).sum { |a, b| a * b }.negative?
        real = real.zip(turn).map { |sum, value| sum + value * weight }
        dual = dual.zip(times.call([*shift, 0.0], turn)).map { |sum, value| sum + value * weight / 2 }
      end
      size = real.sum { |value| value * value }
      back = real.first(3).map(&:-@) + [real[3]]
      place = ->(point, move) { times.call(times.call(real, [*point, 0.0]), back).first(3).zip(times.call(dual, back)).map { |value, shift| (value + move * 2 * shift) / size } }
      primitive = Riggle::Primitive.new(positions: [vec(1, -2, 3)], normals: [vec(0.6, 0, 0.8)], joints: [[0, 1, 2]], weights: [weights])
      scene = Riggle::Scene.new(nodes: axes.zip(angles, shifts).map { |axis, angle, shift| Riggle::Node.new(rotation: quat(axis, angle), translation: vec(*shift)) })
      expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to close(place.call([1, -2, 3], 1))
      expect(Riggle::Skinning.apply_normals(primitive, skin, scene, method: :dqs).first.to_a).to close(place.call([0.6, 0, 0.8], 0))
    end
  end

  it "finds half turns around every axis" do
    # Two numbers of these quaternions are close to zero, so they cannot be divided by.
    small = [0, 1e-7, -1e-7, 1e-3]
    primitive = Riggle::Primitive.new(positions: [vec(1, 2, 3)], normals: [vec(0.6, 0, 0.8)], joints: [[0]], weights: [[1.0]])
    [0, 1, 2].product(small, small, [0, 1e-7]) do |main, one, other, rest|
      axis = [1.0, one, other].rotate(-main)
      scene = Riggle::Scene.new(nodes: [Riggle::Node.new(rotation: quat(axis, Math::PI - rest), translation: vec(4, 5, 6))])
      moved = turn([1, 2, 3], axis, Math::PI - rest).zip([4, 5, 6]).map(&:sum)
      expect(Riggle::Skinning.apply(primitive, Riggle::Skin.new(joints: [0]), scene, method: :dqs).first.to_a).to close(moved)
      expect(Riggle::Skinning.apply_normals(primitive, Riggle::Skin.new(joints: [0]), scene, method: :dqs).first.to_a).to close(turn([0.6, 0, 0.8], axis, Math::PI - rest))
    end
  end

  it "blends moves in a straight line with matrices" do
    shift, stretch = Riggle::Mat4.trs(vec(4, 0, 0), quat([0, 0, 1], 0), vec(1, 1, 1)), Riggle::Mat4.trs(vec(0, 0, 0), quat([0, 0, 1], Math::PI / 2), vec(2, 4, 8))
    primitive = Riggle::Primitive.new(positions: [vec(1, 2, 3)] * 3, normals: [vec(0, 0.6, 0.8)] * 3, joints: [[0, 1]] * 3, weights: [[0.25, 0.75], [1, 3], [0, 0]])
    skin = Riggle::Skin.new(joints: [0, 1])
    scene = scene_of([shift, stretch])
    # The second joint turns (2, 8, 24) by 90 degrees to (-8, 2, 24). Weights count by their share.
    middle = [0.25 * 5 + 0.75 * -8, 0.25 * 2 + 0.75 * 2, 0.25 * 3 + 0.75 * 24]
    expect(Riggle::Skinning.apply(primitive, skin, scene).map(&:to_a)).to match([close(middle), close(middle), [0, 0, 0]])
    # Normals scale by the inverse: (0, 0.6 / 4, 0.8 / 8) turns to (-0.15, 0, 0.1).
    slope = vec(0.75 * -0.15, 0.25 * 0.6, 0.25 * 0.8 + 0.75 * 0.1).normalize.to_a
    expect(Riggle::Skinning.apply_normals(primitive, skin, scene).map(&:to_a)).to match([close(slope), close(slope), [0, 0, 0]])
  end

  it "uses each number of a joint matrix" do
    primitive = Riggle::Primitive.new(positions: [vec(1, 2, 3), vec(-2, 1, 0.5)], normals: [vec(0.6, 0, 0.8), vec(0, 0.6, -0.8)], joints: [[0]] * 2, weights: [[1.0]] * 2)
    skin = Riggle::Skin.new(joints: [0])
    scene = scene_of([odd])
    wanted = primitive.positions.map { |point| odd.transform(point).to_a }
    expect(Riggle::Skinning.apply(primitive, skin, scene).map(&:to_a)).to match(wanted.map { |point| close(point) })
    # Normals stay at right angles to every direction of the surface.
    lines = [[1, 1, 1], [0, 1, -2]].map { |line| rows(odd).first(3).map { |row| row.first(3).zip(line).sum { |a, b| a * b } } }
    flat = Riggle::Primitive.new(positions: [vec(0, 0, 0)], normals: [vec(1, 1, 1).cross(vec(0, 1, -2)).normalize], joints: [[0]], weights: [[1.0]])
    normal = Riggle::Skinning.apply_normals(flat, skin, scene).first
    expect(lines.map { |line| normal.dot(vec(*line)) }).to close([0, 0])
    expect(normal.dot(normal)).to be_within(1e-9).of(1)
    # A matrix without an inverse flattens the model, and the normals follow it.
    flattened = scene_of([Riggle::Mat4.new([1, 2, 3, 0, 0, 1, 1, 0, 1, 3, 4, 0, 0, 0, 0, 1])])
    expect(Riggle::Skinning.apply_normals(primitive, skin, flattened).first.to_a).to close(vec(0.6 + 2.4, 0.8, 0.6 + 3.2).normalize.to_a)
  end

  it "falls back to matrices when a joint shears, stretches, or mirrors" do
    primitive = Riggle::Primitive.new(positions: [vec(1, 2, 3)], normals: [vec(0.6, 0, 0.8)], joints: [[0]], weights: [[1.0]])
    slant = [Math.cos(0.3), Math.sin(0.3)]
    shears = [[[1, 0, 0], [slant[1], slant[0], 0], [0, 0, 1]], [[1, 0, 0], [0, 1, 0], [slant[1], 0, slant[0]]], [[1, 0, 0], [0, 1, 0], [0, slant[1], slant[0]]]]
    others = [[1.001, 1, 1], [1, 1.001, 1], [1, 1, 1.001], [-1, 1, 1]].map { |x, y, z| [[x, 0, 0], [0, y, 0], [0, 0, z]] }
    (shears + others).each do |columns|
      matrix = Riggle::Mat4.new([*columns.transpose.flat_map { |row| [*row, 5] }, 0, 0, 0, 1])
      scene = scene_of([matrix, Riggle::Mat4.identity])
      skin = Riggle::Skin.new(joints: [0, 1])
      expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs)).to eq(Riggle::Skinning.apply(primitive, skin, scene, method: :lbs))
      expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to close(matrix.transform(vec(1, 2, 3)).to_a)
      expect(Riggle::Skinning.apply_normals(primitive, skin, scene, method: :dqs)).to eq(Riggle::Skinning.apply_normals(primitive, skin, scene, method: :lbs))
    end
  end

  it "leaves out what a primitive or a skin does not have" do
    points = [vec(1, 2, 3), vec(4, 5, 6)]
    bare = Riggle::Primitive.new(positions: points)
    scene = Riggle::Scene.new(nodes: [Riggle::Node.new(translation: vec(10, 0, 0)), Riggle::Node.new(translation: vec(0, 20, 0))])
    skin = Riggle::Skin.new(joints: [scene.nodes[1], 0])
    # Without joints, everything hangs on the first one. A skin can also name its nodes themselves.
    %i[lbs dqs].each { |method| expect(Riggle::Skinning.apply(bare, skin, scene, method: method).map(&:to_a)).to match([close([1, 22, 3]), close([4, 25, 6])]) }
    expect(Riggle::Skinning.apply_normals(bare, skin, scene)).to be_nil
    copy = Riggle::Skinning.apply(bare, nil, scene)
    expect(copy).to eq(points)
    expect(copy).not_to equal(points)
    lit = Riggle::Primitive.new(positions: points, normals: [vec(0, 0, 1)] * 2, joints: [[1], [0]])
    expect(Riggle::Skinning.apply(lit, skin, scene).map(&:to_a)).to eq([[11, 2, 3], [4, 25, 6]])
    same = Riggle::Skinning.apply_normals(lit, nil, scene)
    expect(same).to eq(lit.normals)
    expect(same.first).not_to equal(lit.normals.first)
    %i[lbs dqs].each { |method| expect(Riggle::Skinning.apply_normals(lit, skin, scene, method: method).map(&:to_a)).to eq([[0, 0, 1]] * 2) }
    # A vertex without any weight stays where it is.
    free = Riggle::Primitive.new(positions: points.first(1), normals: [vec(0, 0, 1)], joints: [[0]], weights: [[0.0]])
    expect([Riggle::Skinning.apply(free, skin, scene, method: :dqs), Riggle::Skinning.apply_normals(free, skin, scene, method: :dqs)].map { |list| list.first.to_a }).to eq([[1, 2, 3], [0, 0, 1]])
  end

  it "explains wrong methods, weights, and joints" do
    scene = scene_of([Riggle::Mat4.identity])
    skin = Riggle::Skin.new(joints: [0])
    primitive = Riggle::Primitive.new(positions: [vec(1, 2, 3)], normals: [vec(0, 0, 1)], joints: [[0]], weights: [[0.5, 0.5]])
    %i[apply apply_normals].each do |name|
      expect { Riggle::Skinning.public_send(name, primitive, skin, scene, method: :fast) }.to raise_error(ArgumentError, "unknown skinning method: fast; use :lbs or :dqs")
      expect { Riggle::Skinning.public_send(name, primitive, skin, scene, method: :dqs) }.to raise_error(ArgumentError, "skin weights do not match joints")
    end
    expect { Riggle::Skinning.apply_normals(primitive, skin, scene) }.to raise_error(ArgumentError, "skin weights do not match joints")
    primitive.joints = [[1.5]]
    expect { Riggle::Skinning.apply(primitive, skin, scene) }.to raise_error(ArgumentError, "invalid skin joint index: 1.5")
    primitive.joints = [[0]]
    [-1, 1].each { |index| expect { Riggle::Skinning.apply(primitive, Riggle::Skin.new(joints: [index]), scene) }.to raise_error(ArgumentError, "invalid node index: #{index}") }
    # Joints without a weight count nothing, as long as there are no normals.
    pair = Riggle::Primitive.new(positions: [vec(1, 2, 3)], joints: [[0, 1]], weights: [[1.0]])
    both = scene_of([Riggle::Mat4.identity, Riggle::Mat4.trs(vec(9, 9, 9), quat([0, 0, 1], 0), vec(1, 1, 1))])
    expect(Riggle::Skinning.apply(pair, Riggle::Skin.new(joints: [0, 1]), both).first.to_a).to eq([1, 2, 3])
  end
end
