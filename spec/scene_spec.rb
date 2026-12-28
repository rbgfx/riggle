# frozen_string_literal: true

RSpec.describe "Scenes" do
  def vec(x, y, z) = Riggle::Vec3.new(x: x, y: y, z: z)

  let(:corners) { [[0, 0, 0], [1, 0, 0], [0, 1, 0]] }
  let(:points) { corners.map { |corner| vec(*corner) } }

  # A box from the origin with all sides facing outside.
  def box(width, height, depth, **options)
    Riggle.mesh([0, width].product([0, height], [0, depth]), [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]], **options)
  end

  def place(primitives, **options)
    Riggle::Scene.new(nodes: [Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: primitives), **options)])
  end

  it "builds models with the options of a mesh" do
    paint = Riggle::Material.new(name: "paint")
    model = Riggle.mesh([[0, 0, 0], [2, 0, 0], [3, 1, 0], [2, 2, 0], [0, 2r, 0]], [[0, 1, 2, 3, 4]], uvs: [[0.5, 0.25]] * 5, colors: [[1, 0.5, 0], [1, 0.5, 0, 0.25], *[[0, 0, 0]] * 3], material: paint, name: "sign")
    shape = model.meshes.first.primitives.first
    expect([model.meshes.first.name, model.materials, shape.material, shape.mode]).to eq(["sign", [paint], paint, :triangles])
    expect(shape.indices).to eq([0, 1, 2, 0, 2, 3, 0, 3, 4])
    expect(shape.positions.last.to_a).to eq([0.0, 2.0, 0.0]).and all(be_a(Float))
    expect([shape.uvs.first, *shape.colors.first(2)].map(&:to_a)).to eq([[0.5, 0.25], [1, 0.5, 0, 1], [1, 0.5, 0, 0.25]])
    expect(shape.normals).to be_nil
    bare = Riggle.mesh([], [])
    expect([bare.meshes.first.name, bare.materials, bare.bounds, bare.world_primitives.first.uvs, bare.world_primitives.first.colors]).to eq([nil, [], nil, nil, nil])
    expect(Riggle.mesh(corners, [[0, 1, 2]], normals: :smooth).world_primitives.first.normals.map(&:to_a)).to eq([[0, 0, 1]] * 3)
    { [["1", 0, 0]] => '["1", 0, 0]', [[0, 1i, 0]] => "[0, (0+1i), 0]", [[0, 0, Float::INFINITY]] => "[0, 0, Infinity]", [[0, 0, 0, 0]] => "[0, 0, 0, 0]" }.each do |list, shown|
      expect { Riggle.mesh(list, []) }.to raise_error(ArgumentError, "a point needs three finite numbers, got #{shown}")
    end
    { { uvs: [[0, 0, 0]] * 3 } => "uvs needs two numbers for each point, got [0, 0, 0]", { uvs: [[0, 0]] * 4 } => "uvs needs one entry for each of the 3 points, got 4", { uvs: [[0]] * 3 } => "uvs needs two numbers for each point, got [0]",
      { colors: [[0, 0, 0, 0, 0]] * 3 } => "colors needs three or four numbers for each point, got [0, 0, 0, 0, 0]", { colors: [[0, 0]] * 3 } => "colors needs three or four numbers for each point, got [0, 0]",
      { colors: [[0, 0, nil]] * 3 } => "colors needs three or four numbers for each point, got [0, 0, nil]" }.each do |options, message|
      expect { Riggle.mesh(corners, [[0, 1, 2]], **options) }.to raise_error(ArgumentError, message)
    end
    expect { Riggle.mesh(corners, [[0, 1, 2.0]]) }.to raise_error(ArgumentError, "a face needs three or more indices of points, got [0, 1, 2.0]")
  end

  it "keeps the parts it is built from" do
    mesh, node, paint = Riggle::Mesh.new(primitives: []), Riggle::Node.new, Riggle::Material.new
    skin, first, second = Riggle::Skin.new(joints: []), Riggle::SubScene.new(nodes: [0]), Riggle::SubScene.new(nodes: [])
    clip = Riggle::Animation.new(name: "a", channels: [])
    parts = { meshes: [mesh], nodes: [node], materials: [paint], animations: [clip], skins: [skin], scenes: [first, second] }
    scene = Riggle::Scene.new(**parts)
    expect(parts.keys.to_h { |name| [name, scene.public_send(name)] }).to eq(parts)
    expect([scene.default_scene, Riggle::Scene.new(**parts, default_scene: second).default_scene]).to match([equal(first), equal(second)])
    expect(scene.inspect).to eq("#<Riggle::Scene meshes=1 nodes=1 materials=1 animations=1>")
    expect(Riggle::Scene.new.each_mesh.to_a).to eq([])
    seen = []
    expect(Riggle::Scene.new(meshes: [mesh]).each_mesh { |*values| seen << values }).to be_a(Riggle::Scene)
    expect(seen.map { |one, matrix, place| [one, matrix.values, place] }).to eq([[mesh, Riggle::Mat4.identity.values, nil]])
  end

  it "visits the nodes in the order of the file, the parents first" do
    names = %w[root left deep right alone]
    nodes = [[1, 3], [2], [], nil, nil].zip(names).map { |children, name| Riggle::Node.new(name: name, children: children, mesh: Riggle::Mesh.new(name: name, primitives: []), translation: vec(1, 0, 0)) }
    scene = Riggle::Scene.new(nodes: nodes)
    expect(scene.each_mesh.map { |mesh, matrix, node| [mesh.name, matrix[0, 3], node.name] }).to eq([["root", 1, "root"], ["left", 2, "left"], ["deep", 3, "deep"], ["right", 2, "right"], ["alone", 1, "alone"]])
    expect(scene.each_mesh(Riggle::SubScene.new(nodes: [4, 1])).map { |mesh,| mesh.name }).to eq(%w[alone left deep])
    nodes[1].hidden = true
    expect(scene.each_mesh.map { |mesh,| mesh.name }).to eq(%w[root right alone])
    [-1, 5, 9].each { |index| expect { scene.world_matrix(index) }.to raise_error(ArgumentError, "invalid node index: #{index}") }
    expect { scene.world_matrix(Riggle::Node.new(name: "other")) }.to raise_error(ArgumentError, "node is not part of the scene")
  end

  it "turns a node by all numbers of its pose" do
    scene = Riggle::Scene.new(nodes: [Riggle::Node.new])
    scene.apply_pose!(0 => { rotation: [2, 4, 5, 6] })
    expect(scene.nodes.first.rotation.to_a).to match([2, 4, 5, 6].map { |value| be_within(1e-12).of(value / 9.0) })
  end

  it "sets a pose, and goes back to the first one" do
    node = Riggle::Node.new(translation: vec(1, 2, 3), weights: [0.5])
    scene = Riggle::Scene.new(nodes: [Riggle::Node.new, node])
    weights = [1.0]
    expect(scene.apply_pose!(1 => { "translation" => [4, 5, 6], scale: [7, 8, 9], rotation: [0, 0, 3, 4], weights: weights })).to equal(scene)
    expect([node.translation, node.scale, node.rotation].map(&:to_a)).to eq([[4, 5, 6], [7, 8, 9], [0, 0, 0.6, 0.8]])
    node.weights << 2
    expect(weights).to eq([1.0])
    expect { scene.apply_pose!(1 => { color: [1] }) }.to raise_error(ArgumentError, "unsupported animation path: color")
    expect { scene.apply_pose!(1.0 => {}) }.to raise_error(ArgumentError, "invalid node index: 1.0")
    expect(scene.reset_pose!).to equal(scene)
    expect([node.translation.to_a, node.scale, node.rotation, node.weights]).to eq([[1, 2, 3], nil, nil, [0.5]])
    node.translation.x = 9
    node.weights[0] = 9
    scene.reset_pose!
    expect([node.translation.to_a, node.weights]).to eq([[1, 2, 3], [0.5]])
  end

  it "blends with the values that a node has by default" do
    scene = Riggle::Scene.new(nodes: [Riggle::Node.new, Riggle::Node.new])
    full = { translation: [2, 4, 6], rotation: [0, 0, 1, 0], scale: [3, 5, 9], weights: [1, 2] }
    root = Math.sqrt(0.5)
    half = { translation: [1, 2, 3], rotation: [0, 0, be_within(1e-12).of(root), be_within(1e-12).of(root)], scale: [2, 3, 5], weights: [0.5, 1] }
    expect(scene.blend_poses({ 1 => full }, {}, 0.5)).to match(1 => half)
    expect(scene.blend_poses({}, { 0 => full }, "0.5")).to match(0 => half)
    expect(scene.blend_poses({ 0 => { scale: [1, 1, 1] } }, { 1 => { scale: [1, 1, 1] } }, 0.5)).to eq(0 => { scale: [1, 1, 1] }, 1 => { scale: [1, 1, 1] })
    expect(scene.blend_poses({ 0 => { scale: [0, 0, 0] } }, { 0 => { scale: [4, 8, 2] } }, 0.25)).to eq(0 => { scale: [1, 2, 0.5] })
    [-1, 2, 0.0].each { |index| expect { scene.blend_poses({ index => full }, {}, 0) }.to raise_error(ArgumentError, "invalid node index: #{index}") }
    expect { scene.blend_poses({}, {}, Float::NAN) }.to raise_error(ArgumentError, "pose weight must not be NaN")
  end

  it "morphs positions and normals by their weights" do
    lift = Riggle::MorphTarget.new(positions: [vec(0, 0, 2)] * 3, normals: [vec(1, 0, 0)] * 3)
    push = Riggle::MorphTarget.new(positions: [vec(4, 0, 0), vec(0, 4, 0), vec(0, 0, 4)])
    shape = Riggle::Primitive.new(positions: points, normals: [vec(0, 0, 1)] * 3, targets: [lift, push])
    morphed = shape.morph([1.0, 0.25])
    expect(morphed.positions.map(&:to_a)).to eq([[1, 0, 2], [1, 1, 2], [0, 1, 3]])
    expect(morphed.normals.first.to_a).to match([be_within(1e-12).of(Math.sqrt(0.5)), 0, be_within(1e-12).of(Math.sqrt(0.5))])
    expect(shape.positions.map(&:to_a)).to eq(corners)
    expect(shape.morph([0, 0]).positions.map(&:to_a)).to eq(corners)
    expect(shape.morph(nil)).to equal(shape)
    plain = Riggle::Primitive.new(positions: points)
    expect(plain.morph([1.0])).to equal(plain)
    plain.targets = [push]
    expect(plain.morph([1.0]).normals).to be_nil
    expect { shape.morph([1]) }.to raise_error(ArgumentError, "morph weights do not match targets")
  end

  it "describes primitives with all of their parts" do
    full = Riggle::Primitive.new(positions: points, normals: points, uvs: [], colors: [], joints: [], targets: [], indices: [0, 1], mode: :lines)
    expect([full.inspect, full.to_s]).to eq(["#<Riggle::Primitive lines positions=3 indices=2 with normals, uvs, colors, joints, targets>"] * 2)
  end

  it "turns the faces of mirrored parts, but not of others" do
    shape = Riggle::Primitive.new(positions: points + [vec(0, 0, 1)], indices: [0, 1, 2, 1, 2, 3], joints: [[0]] * 4, weights: [[1.0]] * 4)
    indices = ->(scale, **options) { place([shape.dup.tap { |copy| options.each { |name, value| copy[name] = value } }], scale: vec(*scale)).world_primitives.first.indices }
    [[-1, 1, 1], [1, -1, 1], [1, 1, -1], [-1, -2, -3]].each { |scale| expect(indices.call(scale)).to eq([0, 2, 1, 1, 3, 2]) }
    [[1, 1, 1], [-1, -1, 1], [2, -1, -1], [0, 1, 1]].each { |scale| expect(indices.call(scale)).to eq([0, 1, 2, 1, 2, 3]) }
    expect(indices.call([-1, 1, 1], mode: :lines)).to eq([0, 1, 2, 1, 2, 3])
    expect(indices.call([-1, 1, 1], indices: nil)).to be_nil
    # What has moved needs no joints any more.
    moved = place([shape], translation: vec(1, 0, 0)).world_primitives.first
    expect([moved.joints, moved.weights, moved.targets, moved.positions.first.to_a]).to eq([nil, nil, nil, [1, 0, 0]])
    expect(shape.joints.length).to eq(4)
  end

  it "measures the volume of closed models, wherever they are" do
    expect(box(2, 3, 5).volume.abs).to be_within(1e-9).of(30)
    part = box(2, 3, 5).world_primitives
    root = Math.sqrt(0.5)
    turned = place(part, translation: vec(10, -20, 30), rotation: Riggle::Quat.new(x: root, y: 0, z: 0, w: root), scale: vec(2, 1, 1))
    expect(turned.volume).to be_within(1e-9).of(box(2, 3, 5).volume * 2)
    expect(place(part, scale: vec(-1, 1, 1)).volume).to be_within(1e-9).of(box(2, 3, 5).volume)
    # Lines and corners that make no whole triangle do not count.
    loose = Riggle::Primitive.new(positions: part.first.indices.map { |index| part.first.positions[index] } + [vec(9, 9, 9)] * 2)
    lines = Riggle::Primitive.new(positions: points, indices: [0, 1, 2], mode: :lines)
    scene = Riggle::Scene.new(meshes: [Riggle::Mesh.new(primitives: [loose, lines])])
    expect([scene.volume, scene.open_edges]).to eq([box(2, 3, 5).volume, 0])
  end

  it "counts edges as open unless their points are as good as equal" do
    # The same two triangles, whose shared edge is a little apart. The model is as large as two in each direction.
    apart = ->(gap) { Riggle.mesh([[-1, -1, 0], [1, -1, 0], [1, 1, 0], [1 + gap, 1, 0], [-1, 1, 0], [-1 - gap, -1, 0]], [[0, 1, 2], [3, 4, 5]]).open_edges }
    expect([0, 1e-9, 1e-4].map(&apart)).to eq([4, 4, 6])
    sized = ->(size, gap) { Riggle.mesh([[-1, -1, 0], [1, -1, 0], [1, 1, 0], [1 + gap, 1, 0], [-1, 1, 0], [-1 - gap, -1, 0]].map { |point| point.map { |value| value * size } }, [[0, 1, 2], [3, 4, 5]]).open_edges }
    expect([1e-3, 1e3].product([1e-9, 1e-4]).map { |pair| sized.call(*pair) }).to eq([4, 6, 4, 6])
    # The size of a model does not matter, down to the smallest numbers.
    [1e-300, 1e-6, 1e6].each { |size| expect([box(size, size, size), box(size, size * 2, size)].map(&:open_edges)).to eq([0, 0]) }
    expect(Riggle.mesh([[0, 0, 0]] * 3, [[0, 1, 2]]).open_edges).to eq(0)
    expect(Riggle.mesh(corners, [[0, 1, 2]]).open_edges).to eq(3)
    # Two triangles that face opposite sides leave each edge open twice.
    expect(Riggle.mesh([[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], [[0, 1, 2], [0, 3, 2]]).open_edges).to eq(6)
  end

  it "looks along the nodes of its cameras and lights" do
    root = Math.sqrt(0.5)
    matrix = Riggle::Mat4.trs(vec(1, 2, 3), Riggle::Quat.new(x: root, y: 0, z: 0, w: root), vec(2, 2, 2))
    camera, light = Riggle::Camera.new(matrix: matrix), Riggle::Light.new(matrix: matrix)
    rounded = ->(vector) { vector.to_a.map { |value| value.round(9) } }
    # A quarter turn around x takes -z to y, and y to z.
    expect([camera.position, camera.target, camera.up, light.position, light.direction].map(&rounded)).to eq([[1, 2, 3], [1, 4, 3], [0, 0, 1], [1, 2, 3], [0, 1, 0]])
  end
end
