# frozen_string_literal: true

RSpec.describe "glTF files" do
  around { |example| Dir.mktmpdir { |directory| Dir.chdir(directory) { example.run } } }

  let(:codes) { { 5120 => "c*", 5121 => "C*", 5122 => "s<*", 5123 => "S<*", 5125 => "L<*", 5126 => "e*" } }
  let(:data) { +"".b }
  let(:views) { [] }
  let(:accessors) { [] }

  # Adds an accessor with a buffer view of its own, and returns its index.
  def store(type, component, values, **options)
    views << { byteOffset: data.bytesize, byteLength: values.flatten.pack(codes[component]).bytesize }
    data << values.flatten.pack(codes[component])
    accessors << { bufferView: views.length - 1, componentType: component, count: values.length, type: type, **options }
    accessors.length - 1
  end

  # The same, but returns the index of the view.
  def view(...) = accessors[store(...)][:bufferView]

  def write(json, name = "model.gltf")
    buffer = { byteLength: data.bytesize, uri: "data:application/octet-stream;base64,#{[data].pack("m0")}" }
    File.write(name, JSON.generate({ asset: { version: "2.0" }, buffers: [buffer], bufferViews: views.map { |view| { buffer: 0, **view } }, accessors: accessors, **json }))
    name
  end

  def load(json, **options) = Riggle.load(write(json), **options)

  def primitive(json, **options) = load({ meshes: [{ primitives: [json] }] }, **options).meshes.first.primitives.first

  let(:corners) { [[0, 0, 0], [1, 0, 0], [0, 1, 0]] }
  let(:positions) { store("VEC3", 5126, corners) }
  # A picture of one pixel.
  let(:pixel) { ->(color) { Tessel::PNG.encode(Tessel::Image.new(1, 1, fill: color)) } }
  let(:uri) { ->(bytes) { "data:image/png;base64,#{[bytes].pack("m0")}" } }

  it "reads version 2 of the format only" do
    expect(load({ asset: { version: "2.1" }, nodes: [{ name: "a" }] }).nodes.length).to eq(1)
    [{ asset: { version: "1.0" } }, { asset: { version: "12.0" } }, { asset: {} }, { asset: nil }].each do |json|
      expect { load(json) }.to raise_error(Riggle::UnsupportedError, "glTF 2.x is required")
    end
    expect { load({ extensionsRequired: %w[EXT_one KHR_materials_unlit EXT_two] }) }.to raise_error(Riggle::UnsupportedError, "required glTF extensions are not supported: EXT_one, EXT_two")
    expect { load({ extensionsRequired: %w[KHR_materials_ior KHR_lights_punctual] }) }.not_to output.to_stderr
  end

  it "reads every type of number, plain and normalized" do
    { 5120 => [[-128, 127, 64], [-1, 1, 64 / 127.0]], 5121 => [[0, 255, 51], [0, 1, 0.2]], 5122 => [[-32_768, 32_767, 16_384], [-1, 1, 16_384 / 32_767.0]],
      5123 => [[0, 65_535, 13_107], [0, 1, 0.2]], 5125 => [[0, 4_294_967_295, 858_993_459], [0, 1, 0.2]], 5126 => [[-1.5, 0.25, 1e10], [-1.5, 0.25, 1e10]] }.each do |component, (stored, share)|
      plain, normalized = [{}, { normalized: true }].map { |options| store("VEC3", component, [stored], **options) }
      expect([plain, normalized].map { |index| primitive({ attributes: { POSITION: index } }).positions.first.to_a }).to eq([stored, share])
    end
  end

  it "steps through interleaved values" do
    # A position, a color, and a byte that nothing uses for each vertex, after two bytes of something else.
    rows = corners.each_with_index.map { |corner, index| [*corner, 10 * index, 20, 30].pack("e3C3x") }
    data << "xx" << rows.join[0..-2]
    views << { byteOffset: 2, byteLength: 47, byteStride: 16 }
    accessors << { bufferView: 0, componentType: 5126, count: 3, type: "VEC3" } << { bufferView: 0, byteOffset: 12, componentType: 5121, count: 3, type: "VEC3" } <<
      { bufferView: 0, byteOffset: 12, componentType: 5121, count: 3, type: "SCALAR" }
    shape = primitive({ attributes: { POSITION: 0, COLOR_0: 1 } })
    expect(shape.positions.map(&:to_a)).to eq(corners)
    expect(shape.colors.map(&:to_a)).to eq([[0, 20, 30, 1], [10, 20, 30, 1], [20, 20, 30, 1]])
    expect { primitive({ attributes: { POSITION: 0 }, indices: 2 }) }.to raise_error(ArgumentError, "glTF vertex index is out of range")
    views[0][:byteStride] = 15
    expect(primitive({ attributes: { POSITION: 0 } }).positions[1].to_a).not_to eq(corners[1])

    { { byteStride: 11 } => "invalid glTF accessor stride", { byteStride: 16.5 } => "invalid glTF accessor stride", { byteLength: 46 } => "glTF accessor exceeds buffer view" }.each do |change, message|
      views[0] = { byteOffset: 2, byteLength: 47, byteStride: 16, **change }
      expect { primitive({ attributes: { POSITION: 0, COLOR_0: 1 } }) }.to raise_error(ArgumentError, message)
    end
  end

  it "reads accessors only from inside of their buffer view" do
    store("VEC3", 5126, corners + corners)
    { { byteOffset: 36, count: 3 } => nil, { byteOffset: 37, count: 3 } => "glTF accessor exceeds buffer view", { count: 7 } => "glTF accessor exceeds buffer view",
      { count: -1 } => "invalid glTF accessor count", { count: 1.5 } => "invalid glTF accessor count", { count: nil } => "invalid glTF accessor count",
      { byteOffset: 0.5 } => "invalid glTF accessor byte offset", { byteOffset: 72, count: 0 } => nil, { byteOffset: 73, count: 0 } => "glTF accessor exceeds buffer view", { byteOffset: -1 } => "invalid glTF accessor byte offset" }.each do |change, message|
      accessors[0] = { bufferView: 0, componentType: 5126, count: 3, type: "VEC3", **change }
      message ? expect { primitive({ attributes: { POSITION: 0 } }) }.to(raise_error(ArgumentError, message)) : expect(primitive({ attributes: { POSITION: 0 } }).positions.length).to(eq(change[:count]))
    end
    accessors[0] = { bufferView: 0, componentType: 5126, count: 3, type: "VEC3" }
    { { byteOffset: 36, byteLength: 36 } => nil, { byteOffset: 37, byteLength: 36 } => /buffer view/, { byteLength: -1 } => /buffer view/, { byteOffset: 0.5, byteLength: 36 } => /buffer view/,
      { byteLength: 36.5 } => /buffer view/, { byteOffset: -1, byteLength: 37 } => /invalid glTF buffer view/, { byteLength: -1 } => /invalid glTF buffer view/, { buffer: 1, byteLength: 36 } => /buffer view/, { buffer: -1, byteLength: 36 } => /buffer view/, { byteLength: 35 } => /exceeds/ }.each do |view, message|
      views[0] = view
      message ? expect { primitive({ attributes: { POSITION: 0 } }) }.to(raise_error(ArgumentError, message)) : expect(primitive({ attributes: { POSITION: 0 } }).positions.map(&:to_a)).to(eq(corners))
    end
  end

  it "knows the size of every type of number" do
    { 5120 => 1, 5121 => 1, 5122 => 2, 5123 => 2, 5125 => 4, 5126 => 4 }.each do |component, size|
      index = store("SCALAR", component, [1, 2, 3])
      data << "\1" * 64
      accessors[index][:componentType] = component
      read = -> { primitive({ attributes: { POSITION: positions, _EXTRA: index }, indices: index }) }
      # The view is one byte too short for the last number.
      views[accessors[index][:bufferView]][:byteLength] = 3 * size - 1
      expect { read.call }.to raise_error(ArgumentError, "glTF accessor exceeds buffer view")
    end
  end

  it "steps through single numbers" do
    data << [0, 9, 1, 9, 2, 9].pack("C*")
    views << { byteOffset: 0, byteLength: 6, byteStride: 2 }
    accessors << { bufferView: 0, componentType: 5121, count: 3, type: "SCALAR" }
    expect(primitive({ attributes: { POSITION: positions }, indices: 0 }).indices).to eq([0, 1, 2])
  end

  it "fills accessors without a buffer view with zeros, up to a limit" do
    accessors << { componentType: 5126, count: 2, type: "VEC3" } << { componentType: 5121, count: 3, type: "SCALAR" }
    shape = primitive({ attributes: { POSITION: 0 }, indices: 1 })
    expect([shape.positions.map(&:to_a), shape.indices]).to eq([[[0, 0, 0]] * 2, [0, 0, 0]])
    accessors << { componentType: 5121, count: 0, type: "SCALAR" }
    expect(primitive({ attributes: { POSITION: 0 }, indices: 2 }).indices).to eq([])
    { nil => "glTF accessor count is missing", -1 => "invalid glTF accessor count", 2.5 => "invalid glTF accessor count", 10_000_001 => "invalid glTF accessor count" }.each do |count, message|
      accessors[1][:count] = count
      expect { primitive({ attributes: { POSITION: 0 }, indices: 1 }) }.to raise_error(ArgumentError, message)
    end
  end

  it "replaces single values of a sparse accessor" do
    { 5121 => 1, 5123 => 2, 5125 => 4 }.each do |component, size|
      base = store("VEC3", 5122, [[1, 2, 3], [4, 5, 6], [7, 8, 9]], normalized: true)
      # Both parts start behind something else in their view.
      places = view("SCALAR", component, [99, 2, 0])
      values = view("VEC3", 5122, [[9, 9, 9], [32_767, 0, -32_767], [0, 32_767, 0]])
      accessors[base][:sparse] = { count: 2, indices: { bufferView: places, byteOffset: size, componentType: component }, values: { bufferView: values, byteOffset: 6 } }
      expect(primitive({ attributes: { POSITION: base } }).positions.map(&:to_a)).to eq([[0, 1, 0], [4, 5, 6].map { |value| value / 32_767.0 }, [1, 0, -1]])

      every = { count: 3, indices: { bufferView: view("SCALAR", component, [2, 0, 1]), componentType: component }, values: { bufferView: values } }
      accessors << accessors[base].merge(sparse: every)
      expect(primitive({ attributes: { POSITION: accessors.length - 1 } }).positions.map { |point| point.to_a.map(&:round) }).to eq([[1, 0, -1], [0, 1, 0], [0, 0, 0]])
      beyond = { count: 1, indices: { bufferView: view("SCALAR", component, [3]), componentType: component }, values: { bufferView: values } }

      { beyond => "sparse accessor index is out of range", { count: 4 } => "sparse accessor count exceeds accessor count", { indices: { bufferView: places, componentType: component } } => "sparse accessor index is out of range",
        { indices: { bufferView: places, componentType: 5122 } } => "invalid sparse index component type" }.each do |change, message|
        broken = accessors[base].merge(sparse: accessors[base][:sparse].merge(change))
        accessors << broken
        expect { primitive({ attributes: { POSITION: accessors.length - 1 } }) }.to raise_error(ArgumentError, message)
      end
    end
    ones = { count: 1, indices: { bufferView: view("SCALAR", 5121, [1]), componentType: 5121 }, values: { bufferView: view("SCALAR", 5121, [2]) } }
    accessors << { componentType: 5121, count: 3, type: "SCALAR", sparse: ones }
    indices = accessors.length - 1
    expect(primitive({ attributes: { POSITION: positions }, indices: indices }).indices).to eq([0, 2, 0])
  end

  it "reads the attributes of vertices" do
    normals = store("VEC3", 5126, [[0, 0, 1], [0, 1, 0], [1, 0, 0]])
    colors = store("VEC4", 5121, [[255, 0, 51, 102]] * 3, normalized: true)
    sets = [2, 0, 10].map { |first| store("VEC4", 5123, [[first, first + 1, first + 2, first + 3]] * 3) }
    shape = primitive({ attributes: { POSITION: positions, NORMAL: normals, COLOR_0: colors, JOINTS_2: sets[0], JOINTS_0: sets[1], JOINTS_10: sets[2], WEIGHTS_0: colors },
                        targets: [{ POSITION: normals, NORMAL: positions }, {}] })
    expect(shape.normals.map(&:to_a)).to eq([[0, 0, 1], [0, 1, 0], [1, 0, 0]])
    expect(shape.colors.map(&:to_a)).to eq([[1, 0, 0.2, 0.4]] * 3)
    expect(shape.joints).to eq([[0, 1, 2, 3, 2, 3, 4, 5, 10, 11, 12, 13]] * 3)
    expect(shape.weights).to eq([[1, 0, 0.2, 0.4]] * 3)
    expect(shape.targets.first.to_h.transform_values { |list| list.map(&:to_a) }).to eq(positions: [[0, 0, 1], [0, 1, 0], [1, 0, 0]], normals: corners)
    expect(shape.targets.last.to_h).to eq(positions: nil, normals: nil)
    plain = primitive({ attributes: { POSITION: positions } })
    expect(plain.to_h.compact.keys).to eq(%i[positions indices mode])

    scalar = store("SCALAR", 5121, [0, 1, 2])
    { { attributes: { POSITION: positions, COLOR_0: scalar } } => "invalid glTF COLOR_0 accessor type: SCALAR", { attributes: { POSITION: positions, JOINTS_0: normals } } => "invalid glTF JOINTS_0 accessor type: VEC3",
      { attributes: { POSITION: positions, TEXCOORD_0: normals } } => "invalid glTF TEXCOORD_0 accessor type: VEC3", { attributes: { POSITION: positions }, mode: 9 } => "invalid glTF primitive mode: 9",
      { attributes: { POSITION: positions }, indices: normals } => "glTF vertex index is out of range", { attributes: { POSITION: positions }, indices: 99 } => "invalid glTF accessor index" }.each do |json, message|
      expect { primitive(json) }.to raise_error(ArgumentError, message)
    end
    expect { primitive({ attributes: { POSITION: positions }, indices: store("SCALAR", 5121, [3, 1, 0]) }) }.to raise_error(ArgumentError, "glTF vertex index is out of range")
  end

  it "draws strips, fans, and loops of indices" do
    indices = store("SCALAR", 5123, [2, 0, 1, 2, 0])
    { 0 => [:points, [2, 0, 1, 2, 0]], 1 => [:lines, [2, 0, 1, 2, 0]], 2 => [:lines, [2, 0, 0, 1, 1, 2, 2, 0, 0, 2]], 3 => [:lines, [2, 0, 0, 1, 1, 2, 2, 0]],
      5 => [:triangles, [2, 0, 1, 0, 2, 1, 1, 2, 0]], 6 => [:triangles, [0, 1, 2, 1, 2, 2, 2, 0, 2]] }.each do |mode, expected|
      shape = primitive({ attributes: { POSITION: positions }, indices: indices, mode: mode })
      expect([shape.mode, shape.indices]).to eq(expected)
    end
  end

  it "keeps the names, and the weights of a mesh or a node" do
    shape = { attributes: { POSITION: positions }, targets: [{ POSITION: positions }] * 2 }
    scene = load({ meshes: [{ name: "hand", primitives: [shape], weights: [0.5, 1] }, { primitives: [shape] }, { primitives: [{ attributes: { POSITION: positions } }] }],
                   nodes: [{ name: "left", mesh: 0 }, { mesh: 0, weights: [0, 2] }, { mesh: 1, children: [0, 1] }, { mesh: 2 }, {}] })
    expect(scene.meshes.map { |mesh| [mesh.name, mesh.weights] }).to eq([["hand", [0.5, 1]], [nil, [0, 0]], [nil, nil]])
    expect(scene.nodes.map { |node| [node.name, node.weights, node.children, node.mesh && scene.meshes.index { |mesh| mesh.equal?(node.mesh) }] })
      .to eq([["left", [0.5, 1], [], 0], [nil, [0, 2], [], 0], [nil, [0, 0], [0, 1], 1], [nil, nil, [], 2], [nil, nil, [], nil]])
    # Each node has weights of its own.
    scene.nodes[0].weights[0] = 7
    expect(scene.meshes[0].weights).to eq([0.5, 1])
    expect(scene.each_mesh.map { |mesh,| mesh.name }).to eq([nil, "hand", "hand", nil])
  end

  it "places nodes by their parts or their matrix" do
    root = Math.sqrt(0.5)
    scene = load({ nodes: [{ translation: [1, 2, 3], rotation: [0, 0, root, root], scale: [2, 3, 4] }, { matrix: (1..16).to_a }, {}] })
    expect(scene.world_matrix(0).values.map { |value| value.round(9) }).to eq([0, -3, 0, 1, 2, 0, 0, 2, 0, 0, 4, 3, 0, 0, 0, 1])
    expect(scene.world_matrix(1).values).to eq([1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15, 4, 8, 12, 16])
    expect(scene.world_matrix(2).values).to eq(Riggle::Mat4.identity.values)
    expect([scene.nodes[2].translation, scene.nodes[2].rotation, scene.nodes[2].scale].map(&:to_a)).to eq([[0, 0, 0], [0, 0, 0, 1], [1, 1, 1]])
    expect(scene.nodes.map(&:matrix).map(&:nil?)).to eq([true, false, true])
  end

  it "reads skins" do
    binds = store("MAT4", 5126, [(1..16).to_a, (17..32).to_a])
    scene = load({ nodes: [{}, { skin: 1 }], skins: [{ joints: [1, 0], inverseBindMatrices: binds, skeleton: 1 }, { joints: [0] }] })
    first, second = scene.skins
    expect([first.joints, first.skeleton, second.joints, second.skeleton, second.inverse_bind_matrices]).to eq([[1, 0], 1, [0], nil, nil])
    expect(first.inverse_bind_matrices.map { |matrix| matrix.values.first(4) }).to eq([[1, 5, 9, 13], [17, 21, 25, 29]])
    expect(scene.nodes.map(&:skin)).to eq([nil, 1])
    expect { load({ nodes: [{}], skins: [{}] }) }.to raise_error(ArgumentError, "invalid glTF: joints is missing")
  end

  it "reads every kind of animation" do
    times = store("SCALAR", 5126, [0, 2])
    turns = store("VEC4", 5126, [[0, 0, 0, 1], [0, 0, 1, 0]])
    weights = store("SCALAR", 5126, (1..12).to_a)
    none = store("SCALAR", 5126, [])
    scene = load({ nodes: [{}, {}], animations: [
      { name: "turn", samplers: [{ input: times, output: turns, interpolation: "STEP" }, { input: times, output: weights, interpolation: "CUBICSPLINE" }, { input: times, output: weights }],
        channels: [{ sampler: 0, target: { node: 1, path: "rotation" } }, { sampler: 1, target: { node: 0, path: "weights" } }, { sampler: 2, target: { node: 0, path: "weights" } }, { sampler: 0, target: { path: "scale" } }] },
      { samplers: [{ input: none, output: none }], channels: [{ sampler: 0, target: { node: 0, path: "weights" } }] }
    ] })
    turn, empty = scene.animations
    expect([turn.name, turn.duration, empty.name, empty.duration]).to eq(["turn", 2, nil, 0])
    expect(turn.channels.map { |channel| [channel.node_index, channel.path, channel.interpolation, channel.times, channel.values] }).to eq([
      [1, :rotation, "STEP", [0, 2], [[0, 0, 0, 1], [0, 0, 1, 0]]], [0, :weights, "CUBICSPLINE", [0, 2], (1..12).each_slice(2).to_a], [0, :weights, "LINEAR", [0, 2], (1..12).each_slice(6).to_a]
    ])
    expect(empty.channels.first.values).to eq([])
    broken = ->(**sampler) { load({ nodes: [{}], animations: [{ samplers: [{ input: times, output: turns }.merge(sampler).compact], channels: [{ sampler: 0, target: { node: 0, path: "rotation" } }] }] }) }
    { { interpolation: "CUBICSPLINE" } => "glTF animation output count does not match its input", { output: weights } => "glTF animation output count does not match its input",
      { output: none } => "glTF animation output count does not match its input",
      { input: nil } => "invalid glTF: input is missing", { output: nil } => "invalid glTF: output is missing" }.each do |sampler, message|
      expect { broken.call(**sampler) }.to raise_error(ArgumentError, message)
    end
    few = { samplers: [{ input: times, output: store("SCALAR", 5126, [1]) }], channels: [{ sampler: 0, target: { node: 0, path: "weights" } }] }
    expect { load({ nodes: [{}], animations: [few] }) }.to raise_error(ArgumentError, "glTF animation output count does not match its input")
  end

  it "chooses the scene that a file names" do
    json = { nodes: [{}, {}], scenes: [{ name: "one", nodes: [1] }, { nodes: [0, 1] }, {}] }
    scene = load(json)
    expect(scene.scenes.map { |part| [part.name, part.nodes] }).to eq([["one", [1]], [nil, [0, 1]], [nil, []]])
    expect(scene.default_scene).to equal(scene.scenes.first)
    second = load({ **json, scene: 1 })
    expect(second.default_scene).to equal(second.scenes[1])
    expect(load({ nodes: [{}] }).default_scene).to be_nil
    expect { load({ **json, scenes: [{ nodes: [2] }] }) }.to raise_error(ArgumentError, "invalid glTF node index")
  end

  it "reads materials, and fills in what they leave open" do
    picture = uri.call(pixel.call("#336699"))
    json = { images: [{ uri: picture }, { uri: uri.call(pixel.call("#ff0000")) }], textures: [{ source: 1 }, { source: 0 }, { source: 0 }] }
    full = { name: "skin", alphaMode: "BLEND", emissiveFactor: [0, 0.5, 1], emissiveTexture: { index: 1 }, normalTexture: { index: 2 },
             pbrMetallicRoughness: { baseColorFactor: [0.1, 0.2, 0.3, 0.4], baseColorTexture: { index: 0 }, metallicFactor: 0.25, roughnessFactor: 0.75, metallicRoughnessTexture: { index: 1 } } }
    one, two = load({ **json, materials: [full, {}] }).materials
    textures = %i[base_color_texture metallic_roughness_texture emissive_texture normal_texture]
    expect(textures.map { |name| one[name].image[0, 0] }).to eq([[255, 0, 0, 255], *[[51, 102, 153, 255]] * 3])
    expect(one.to_h.except(*textures)).to eq(name: "skin", base_color_factor: [0.1, 0.2, 0.3, 0.4], emissive: [0, 0.5, 1], alpha_mode: "BLEND", metallic: 0.25, roughness: 0.75,
                                             alpha_cutoff: 0.5, double_sided: false, unlit: false, transmission: 0.0, ior: 1.5, normal_scale: 1.0)
    expect(two.to_h).to eq(name: nil, base_color_factor: [1, 1, 1, 1], base_color_texture: nil, emissive: [0, 0, 0], alpha_mode: "OPAQUE", metallic: 1.0, roughness: 1.0, metallic_roughness_texture: nil,
                           emissive_texture: nil, alpha_cutoff: 0.5, double_sided: false, unlit: false, transmission: 0.0, ior: 1.5, normal_texture: nil, normal_scale: nil)
    small = load({ **json, materials: [full] }, preview: 8).materials.first
    expect(textures.map { |name| small[name]&.image&.width }).to eq([1, nil, 1, nil])

    { { pbrMetallicRoughness: { metallicFactor: [1] } } => "glTF metallicFactor must be a number", { pbrMetallicRoughness: { roughnessFactor: nil } } => "glTF roughnessFactor must be a number",
      { emissiveFactor: [1, 1] } => "glTF emissiveFactor must be 3 numbers", { emissiveFactor: [1, 1, "1"] } => "glTF emissiveFactor must be 3 numbers",
      { pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1, 1] } } => "glTF baseColorFactor must be 4 numbers", { normalTexture: { index: 3 } } => "invalid glTF texture index" }.each do |material, message|
      expect { load({ **json, materials: [material] }) }.to raise_error(ArgumentError, message)
    end
    expect { load({ images: [{ uri: picture }], textures: [{ source: 1 }] }) }.to raise_error(ArgumentError, "invalid glTF image index")
  end

  it "reads old materials with specular and glossiness" do
    glossy = ->(**values) { load({ materials: [{ extensions: { KHR_materials_pbrSpecularGlossiness: values } }] }).materials.first }
    expect([glossy.call(glossinessFactor: 0.25).roughness, glossy.call.roughness, glossy.call.metallic, glossy.call.base_color_factor]).to eq([0.75, 0, 0, [1, 1, 1, 1]])
  end

  it "reads images from a buffer, a file, and the text itself" do
    bytes = %w[#ff0000 #00ff00 #0000ff].map(&pixel)
    data << "xyz" << bytes[0]
    views << { byteOffset: 3, byteLength: bytes[0].bytesize }
    File.binwrite("green one.png", bytes[1])
    json = { images: [{ bufferView: 0, mimeType: "image/png" }, { uri: "green%20one.png" }, { uri: uri.call(bytes[2]) }], textures: Array.new(3) { |index| { source: index } },
             materials: Array.new(3) { |index| { pbrMetallicRoughness: { baseColorTexture: { index: index } }, normalTexture: { index: index } } } }
    materials = load(json).materials
    %i[base_color_texture normal_texture].each do |name|
      expect(materials.map { |material| material[name].image[0, 0] }).to eq([[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255]])
    end
    expect(materials.map { |material| material.base_color_texture.path }).to eq([nil, File.expand_path("green one.png"), nil])
    # The normal map alone stays as it is in the file until something reads it.
    json[:materials] = Array.new(3) { |index| { normalTexture: { index: index } } }
    waiting = load(json).materials.map(&:normal_texture)
    expect(waiting.map(&:encoded)).to eq(bytes)
    expect(waiting.map { |texture| texture[:image].inspect[/ .+/] }).to eq([" image 0>", " green%20one.png>", " image 2>"])
    waiting.each(&:image)
    expect(waiting.map(&:encoded)).to eq([nil] * 3)

    # A view starts at the first byte when it does not say where.
    data.replace(bytes[0])
    views.replace([{ byteLength: bytes[0].bytesize }])
    expect(load({ **json, materials: [{ emissiveTexture: { index: 0 } }] }).materials.first.emissive_texture.image[0, 0]).to eq([255, 0, 0, 255])

    expect { load({ images: [{ uri: "data:image/png,abc" }] }) }.to raise_error(Riggle::UnsupportedError, "unsupported glTF image URI")
    expect { load({ images: [{}] }) }.to raise_error(ArgumentError, "invalid glTF: bufferView is missing")
    expect { load({ images: [{ uri: "lost.png" }] }) }.to raise_error(Errno::ENOENT)
  end

  it "names images of other formats, and damaged ones" do
    use = ->(*images) { load({ images: images, textures: images.each_index.map { |index| { source: index } }, materials: images.each_index.map { |index| { emissiveTexture: { index: index } } } }) }
    others = { "a" => "\xABKTX 20", "b" => "RIFF\n\n\n\nWEBPVP8 ", "c" => "nothing" }.map { |name, bytes| { name: name, bufferView: views.length }.tap { views << { byteOffset: data.bytesize, byteLength: bytes.bytesize }; data << bytes.b } }
    expect { use.call(*others) }.to output("Riggle: model.gltf: skipped images that Tessel cannot decode: a (KTX), b (WebP), c (unknown format)\n").to_stderr
    damaged = uri.call(pixel.call("#ff0000")[0, 40])
    expect { use.call({ uri: uri.call(pixel.call("#ff0000")) }, { uri: damaged }) }.to raise_error(Tessel::DecodeError, /\Aimage 1: ./)
    expect { use.call({ uri: damaged, name: "leaf" }) }.to raise_error(Tessel::DecodeError, /\Aleaf: ./)
  end

  it "reads files beside the model or below another folder" do
    Dir.mkdir("parts")
    data << corners.flatten.pack("e*")
    views << { byteLength: 36 }
    accessors << { bufferView: 0, componentType: 5126, count: 3, type: "VEC3" }
    json = { meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }] }
    points = ->(name, **options) { load({ **json, buffers: [{ uri: name, byteLength: 36 }] }, **options).meshes.first.primitives.first.positions.map(&:to_a) }
    ["parts/a b.bin", "a%20c.bin", "parts/#{"caf\u00e9"}.bin"].each { |name| File.binwrite(name, data) }
    ["parts/a%20b.bin", "parts/a b.bin", "a%20c.bin", "parts/caf%C3%A9.bin", "parts/../parts/a b.bin"].each { |name| expect(points.call(name)).to eq(corners) }
    expect(points.call("a%20b.bin", base_dir: "parts")).to eq(corners)
    expect { points.call("a%20c.bin", base_dir: "parts") }.to raise_error(Errno::ENOENT)
    ["../a%20c.bin", File.expand_path("a%20c.bin"), "%2E%2E/a%20c.bin"].each { |name| expect { points.call(name, base_dir: "parts") }.to raise_error(ArgumentError, "buffer escapes base_dir") }
  end

  it "checks the data of a buffer" do
    views << { byteLength: 4 }
    buffer = ->(**options) { load({ buffers: [options] }) }
    expect { buffer.call(uri: "data:;base64,AAAA", byteLength: 4) }.to raise_error(ArgumentError, "glTF buffer is truncated")
    expect { buffer.call(uri: "data:,AAAAAA", byteLength: 4) }.to raise_error(Riggle::UnsupportedError, "unsupported glTF data URI")
    expect { buffer.call(byteLength: 4) }.to raise_error(ArgumentError, "glTF buffer has no data")
    expect { buffer.call(byteLength: 4, extensions: { EXT_meshopt_compression: { fallback: true } }) }.to raise_error(ArgumentError, "glTF buffer has no data")
    expect { buffer.call(byteLength: 4, extensions: { EXT_other: { fallback: true } }) }.to raise_error(Riggle::UnsupportedError, "glTF buffer is only stored with EXT_other, which is not supported")
    expect { buffer.call(byteLength: 4, extensions: { EXT_other: {} }) }.to raise_error(ArgumentError, "glTF buffer has no data")
    expect(buffer.call(uri: "data:;base64,AAAAAAAA", byteLength: 4).meshes).to eq([])
  end

  it "gives a spot light the angles that a file leaves open" do
    lights = [{ type: "spot" }, { type: "spot", spot: { innerConeAngle: 0.25, outerConeAngle: 0.5 } }, { type: "point" }].map { |light| { extensions: { KHR_lights_punctual: { light: light } } } }
    json = { extensions: { KHR_lights_punctual: { lights: lights.map { |node| node[:extensions][:KHR_lights_punctual][:light] } } }, nodes: Array.new(3) { |index| { extensions: { KHR_lights_punctual: { light: index } } } } }
    expect(load(json).lights.map { |light| [light.inner_angle, light.outer_angle] }).to eq([[0.0, Math::PI / 4], [0.25, 0.5], [nil, nil]])
  end

  it "moves, turns, or scales a texture by the parts that a file has" do
    places = store("VEC2", 5126, [[0.25, 0.5], [1, 0], [0, 1]])
    uvs = lambda do |transform|
      json = { materials: [{ pbrMetallicRoughness: { baseColorTexture: { index: 0, extensions: { KHR_texture_transform: transform } } } }], images: [{ uri: uri.call(pixel.call("#ffffff")) }], textures: [{ source: 0 }] }
      load({ **json, meshes: [{ primitives: [{ attributes: { POSITION: positions, TEXCOORD_0: places }, material: 0 }] }] }).meshes.first.primitives.first.uvs.first.to_a.map { |value| value.round(9) }
    end
    expect([{}, { offset: [1, 2] }, { scale: [2, 4] }, { rotation: Math::PI / 2 }].map(&uvs)).to eq([[0.25, 0.5], [1.25, 2.5], [0.5, 2], [0.5, -0.25]])
  end

  it "finds the first values that are missing or wrong" do
    { { bufferViews: [{}] } => "invalid glTF: buffer is missing", { cameras: [{ type: "perspective" }] } => "invalid glTF: perspective is missing",
      { cameras: [{ type: "fisheye" }] } => 'invalid glTF camera type: "fisheye"', { nodes: 5 } => /\Ainvalid glTF: a value has the wrong type \(.+\)\z/m,
      { nodes: [{ children: "a" }] } => /wrong type/, { nodes: [{ children: [1] }, { children: [0] }, {}] } => "invalid glTF node hierarchy: cycle",
      { nodes: [{ children: [1, 1] }, {}] } => "invalid glTF node hierarchy: multiple parents", { nodes: [{ mesh: 0 }] } => "invalid glTF mesh index" }.each do |json, message|
      expect { load(json) }.to raise_error(ArgumentError, message)
    end
    expect(load({ nodes: [{ children: [1, 2] }, { children: [3] }, {}, {}, { children: [5] }, {}] }).nodes.length).to eq(6)
  end

  describe "in one binary file" do
    def binary(*chunks, version: 2, length: nil)
      body = chunks.map { |type, bytes| [bytes.bytesize, type].pack("L<2") + bytes.b }.join
      File.binwrite("model.glb", ["glTF", version, length || 12 + body.bytesize].pack("a4L<2") + body)
      "model.glb"
    end

    let(:json) do
      JSON.generate(asset: { version: "2.0" }, buffers: [{ byteLength: 36 }], bufferViews: [{ buffer: 0, byteLength: 36 }],
                    accessors: [{ bufferView: 0, componentType: 5126, count: 3, type: "VEC3" }], meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }])
    end
    let(:floats) { corners.flatten.pack("e*") }

    it "reads the chunks it knows" do
      [[[0x4E4F534A, json], [0x004E4942, floats]], [[0x4E4F534A, "#{json}  "], [0x12345678, "secret"], [0x004E4942, "#{floats}\0\0"]], [[0x4E4F534A, "\uFEFF#{json}"], [0x004E4942, floats]]].each do |chunks|
        expect(Riggle.load(binary(*chunks)).meshes.first.primitives.first.positions.map(&:to_a)).to eq(corners)
      end
      # Only the first buffer is the one of the file.
      other = json.sub('"buffers":[', "\"buffers\":[{\"byteLength\":1,\"uri\":\"data:;base64,AAAA\"},").sub('"buffer":0', '"buffer":1')
      expect { Riggle.load(binary([0x4E4F534A, other], [0x004E4942, floats])) }.to raise_error(ArgumentError, "glTF buffer has no data")
    end

    it "rejects files that are cut off or damaged" do
      whole = File.binread(binary([0x4E4F534A, json], [0x004E4942, floats]))
      read = lambda do |bytes|
        File.binwrite("model.glb", bytes)
        Riggle.load("model.glb")
      end
      sized = ->(bytes) { bytes.dup.tap { |copy| copy[8, 4] = [copy.bytesize].pack("L<") } }
      expect(read.call(sized.call(whole + "\0" * 8)).meshes.length).to eq(1)
      [1, 4, 7].each { |rest| expect { read.call(sized.call(whole + "\0" * rest)) }.to raise_error(ArgumentError, "truncated GLB chunk") }
      expect { read.call(sized.call(whole[0..-2])) }.to raise_error(ArgumentError, "truncated GLB chunk")
      ["glTF", "glTF\2\0\0\0", whole[0, 11]].each { |bytes| expect { read.call(bytes) }.to raise_error(ArgumentError, "invalid GLB") }
      expect { Riggle.load(binary([0x4E4F534A, json], length: 100)) }.to raise_error(ArgumentError, "invalid GLB")
      expect { Riggle.load(binary([0x4E4F534A, json], version: 1)) }.to raise_error(ArgumentError, "invalid GLB")
      expect { Riggle.load(binary([0x004E4942, floats])) }.to raise_error(ArgumentError, "GLB is missing JSON")
      expect { Riggle.load(binary([0x4E4F534A, json])) }.to raise_error(ArgumentError, "glTF buffer has no data")
      expect { Riggle.load(binary([0x4E4F534A, "{"])) }.to raise_error(ArgumentError, /\Ainvalid glTF JSON: ./)
      File.binwrite("model.glb", "glTF\2\0\0\0")
      expect { Riggle.load("model.glb") }.to raise_error(ArgumentError, "invalid GLB")
      [[7, "\0" * 7], [12, [5, 0x4E4F534A].pack("L<2") + "{}  "]].each do |size, rest|
        File.binwrite("model.glb", ["glTF", 2, 12 + size].pack("a4L<2") + rest)
        expect { Riggle.load("model.glb") }.to raise_error(ArgumentError, "truncated GLB chunk")
      end
    end
  end
end
