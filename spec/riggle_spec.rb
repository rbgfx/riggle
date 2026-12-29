# frozen_string_literal: true

require "pp"

RSpec.describe Riggle do
  it "draws the same pictures when normals and buffers are shared between them" do
    require "riggle/preview"
    model = Riggle.mesh([[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]], [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]]).world_primitives
    options = { width: 24, height: 18, edges: "#ff0000" }
    shaded = Riggle::Preview.shade(model, :flat)
    expect(model.first.normals).to be_nil

    buffers = {}.compare_by_identity
    [0, 90].each do |turn|
      shared = Riggle::Preview.render(shaded, turn: turn, buffers: buffers, **options)
      expect(shared.to_rgba_bytes).to eq(Riggle::Preview.render(model, turn: turn, **options).to_rgba_bytes)
    end
    expect(buffers.length).to eq(1)
  end

  it "catches all of its errors by their base class" do
    [Riggle::UnsupportedError].each do |kind|
      caught = begin
        raise kind, "message"
      rescue Riggle::Error => error
        error
      end
      expect(caught).to be_a(kind).and be_a(ArgumentError)
    end
    expect(Riggle::Error === ArgumentError.new).to be(false)
  end

  it "reads and writes models inside of a Ractor", if: defined?(Ractor) && Ractor.method_defined?(:value) do
    script = <<~RUBY
      Warning[:experimental] = false
      scene = Riggle.mesh([[0, 0, 0], [1, 0, 0], [0, 1, 0]], [[0, 1, 2]], uvs: [[0, 0], [1, 0], [0, 1]])
      same = %w[glb stl ply].map do |format|
        scene.public_send("write_\#{format}", "one.\#{format}")
        copy = Ractor.new(format) { |name| Riggle.load("one.\#{name}").public_send("write_\#{name}", "two.\#{name}") }.value
        File.binread(copy) == File.binread("one.\#{format}")
      end
      print same.inspect
    RUBY
    Dir.mktmpdir do |directory|
      output, = Open3.capture2e(RbConfig.ruby, "-I#{File.expand_path("../lib", __dir__)}", "-rriggle", "-e", script, chdir: directory)
      expect(output).to eq("[true, true, true]")
    end
  end

  it "has a version number" do
    expect(Riggle::VERSION).not_to be nil
  end

  it "describes models without their vertices at a prompt" do
    vertices = [[0, 0, 0], [1, 0, 0], [0, 1, 0]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    primitive = Riggle::Primitive.new(positions: vertices, normals: vertices, indices: [0, 1, 2])
    channel = Riggle::Channel.new(node_index: 2, path: "rotation", times: [0.0, 1.0], values: [[0, 0, 0, 1]] * 2)
    scene = Riggle::Scene.new(meshes: [Riggle::Mesh.new(primitives: [primitive])])

    expect(primitive.inspect).to eq("#<Riggle::Primitive triangles positions=3 indices=3 with normals>")
    expect(primitive.pretty_inspect).to eq("#{primitive.inspect}\n")
    expect(Riggle::Primitive.new.inspect).to eq("#<Riggle::Primitive triangles positions=0 indices=0>")
    expect(channel.inspect).to eq("#<Riggle::Channel rotation node=2 keys=2>")
    expect(scene.inspect).to eq("#<Riggle::Scene meshes=1 nodes=0 materials=0 animations=0>")
  end

  it "builds a model from points and faces" do
    corners = [0, 1].product([0, 1], [0, 1])
    faces = [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
    red = Riggle::Material.new(name: "red", base_color_factor: [1, 0, 0, 1])
    cube = Riggle.mesh(corners, faces, normals: :flat, colors: corners, uvs: corners.map { |x, y, _| [x, y] }, material: red, name: "cube")

    Dir.mktmpdir do |directory|
      %w[glb stl].each { |format| cube.public_send(:"write_#{format}", File.join(directory, "cube.#{format}")) }
      copy = Riggle.load(File.join(directory, "cube.glb")).world_primitives.first
      expect(copy.positions.zip(copy.normals)).to all(satisfy { |point, normal| (point - Riggle::Vec3.new(x: 0.5, y: 0.5, z: 0.5)).dot(normal).round(6) == 0.5 })
      expect(copy.colors.map { |color| color.to_a.first(3) }).to eq(copy.positions.map(&:to_a))
      expect([copy.indices.length, copy.uvs.length, copy.material.name]).to eq([36, 36, "red"])
      expect(Riggle.load(File.join(directory, "cube.stl")).world_primitives.first.positions.length).to eq(8)
    end
    point = Struct.new(:x, :y, :z).new(1, 2, 3)
    expect(Riggle.mesh([point] * 3, [[0, 1, 2]]).world_primitives.first.positions.first.to_a).to eq([1.0, 2.0, 3.0])
  end

  it "names mistakes in points, faces, and options" do
    points = [[0, 0, 0], [1, 0, 0], [0, 1, 0]]
    expect { Riggle.mesh([0, 0, 0], []) }.to raise_error(ArgumentError, "a point needs three finite numbers, got 0")
    expect { Riggle.mesh([[0, 0]], []) }.to raise_error(ArgumentError, "a point needs three finite numbers, got [0, 0]")
    expect { Riggle.mesh([[0, 0, Float::NAN]], []) }.to raise_error(ArgumentError, /three finite numbers/)
    [[0, 1, 3], [0, 1], [0, 1, -1]].each { |face| expect { Riggle.mesh(points, [face]) }.to raise_error(ArgumentError, "a face needs three or more indices of points, got #{face}") }
    expect { Riggle.mesh(points, [0, 1, 2]) }.to raise_error(ArgumentError, /a face needs/)
    expect { Riggle.mesh(points, [[0, 1, 2]], colors: [[1, 0, 0]]) }.to raise_error(ArgumentError, "colors needs one entry for each of the 3 points, got 1")
    expect { Riggle.mesh(points, [[0, 1, 2]], colors: %w[red red red]) }.to raise_error(ArgumentError, 'colors needs three or four numbers for each point, got "red"')
    expect { Riggle.mesh(points, [[0, 1, 2]], uvs: [[0, 0], nil, [1, 1]]) }.to raise_error(ArgumentError, "uvs needs two numbers for each point, got nil")
    expect { Riggle.mesh(points, [[0, 1, 2]], material: "red") }.to raise_error(ArgumentError, 'material needs a Riggle::Material, got "red"')
    expect { Riggle.mesh(points, [[0, 1, 2]], normals: :round) }.to raise_error(ArgumentError, /unknown normals: :round; use :keep/)
    expect { Riggle.load("model.obj", normals: :round) }.to raise_error(ArgumentError, /unknown normals: :round/)
  end

  it "loads OBJ faces and generates normals" do
    path = File.join(Dir.tmpdir, "riggle-test.obj")
    File.write(path, <<~OBJ)
      v 0 0 0
      v 1 0 0
      v 0 1 0
      f 1 2 3
    OBJ

    primitive = Riggle.load(path, normals: :smooth).meshes.first.primitives.first

    expect(primitive.indices).to eq([0, 1, 2])
    expect(primitive.normals.first.to_a).to eq([0.0, 0.0, 1.0])
  end

  it "reads glTF names that are not UTF-8" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "names.gltf")
      File.binwrite(path, %({"asset":{"version":"2.0"},"nodes":[{"name":"Stra\xDFe"}],"scenes":[{"nodes":[0]}]}).b)

      expect(Riggle.load(path).nodes.first.name).to eq("Stra\uFFFDe")
    end
  end

  it "reads a minimal glTF data URI" do
    values = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0].pack("e*")
    uri = "data:application/octet-stream;base64,#{[values].pack("m0")}"
    path = File.join(Dir.tmpdir, "riggle-test.gltf")
    File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "buffers" => [{ "uri" => uri, "byteLength" => values.bytesize }], "bufferViews" => [{ "buffer" => 0, "byteOffset" => 0, "byteLength" => values.bytesize }], "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 3, "type" => "VEC3" }], "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }]))

    expect(Riggle.load(path).meshes.first.primitives.first.positions.length).to eq(3)
  end

  it "rejects invalid glTF accessor and buffer view references" do
    bytes = [1.0, 2.0, 3.0].pack("e*")
    uri = "data:application/octet-stream;base64,#{[bytes].pack('m0')}"
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => uri, "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => bytes.bytesize }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 1, "type" => "VEC3" }],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid-reference.gltf")
      [-1, 1].each do |index|
        document["meshes"][0]["primitives"][0]["attributes"]["POSITION"] = index
        File.write(path, JSON.generate(document))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, /glTF accessor index/)
      end

      document["meshes"][0]["primitives"][0]["attributes"]["POSITION"] = 0
      [-1, 1].each do |index|
        document["accessors"][0]["bufferView"] = index
        File.write(path, JSON.generate(document))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, /glTF buffer view index/)
      end
    end
  end

  it "rejects negative glTF scene references instead of using the last item" do
    bytes = [1.0, 2.0, 3.0].pack("e*")
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack('m0')}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => bytes.bytesize }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 1, "type" => "VEC3" }],
      "images" => [{ "uri" => "data:image/png;base64," }],
      "textures" => [{ "source" => 0 }],
      "materials" => [{ "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => 0 } } }],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 }, "material" => 0 }] }],
      "nodes" => [{ "mesh" => 0, "skin" => 0, "children" => [] }],
      "skins" => [{ "joints" => [0], "skeleton" => 0 }]
    }
    animation = lambda do |json, sampler:, node:|
      json["animations"] = [{ "samplers" => [{ "input" => 0, "output" => 0 }],
                              "channels" => [{ "sampler" => sampler, "target" => { "node" => node, "path" => "translation" } }] }]
    end
    changes = [
      ["image", ->(json) { json["textures"][0]["source"] = -1 }],
      ["texture", ->(json) { json["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"] = -1 }],
      ["material", ->(json) { json["meshes"][0]["primitives"][0]["material"] = -1 }],
      ["mesh", ->(json) { json["nodes"][0]["mesh"] = -1 }],
      ["node", ->(json) { json["nodes"][0]["children"] = [-1] }],
      ["node", ->(json) { json["skins"][0]["joints"] = [-1] }],
      ["node", ->(json) { json["skins"][0]["skeleton"] = -1 }],
      ["skin", ->(json) { json["nodes"][0]["skin"] = -1 }],
      ["animation sampler", ->(json) { animation.call(json, sampler: -1, node: 0) }],
      ["node", ->(json) { animation.call(json, sampler: 0, node: -1) }]
    ]
    Dir.mktmpdir do |directory|
      path = File.join(directory, "scene.gltf")
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path, load_images: false) }.not_to raise_error
      changes.each do |kind, change|
        invalid = JSON.parse(JSON.generate(document))
        change.call(invalid)
        File.write(path, JSON.generate(invalid))
        expect { Riggle.load(path, load_images: false) }.to raise_error(ArgumentError, /glTF #{kind} index/)
      end
    end
  end

  it "rejects cyclic or ambiguous glTF node hierarchies" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "nodes.gltf")
      [[{ "children" => [0] }],
       [{ "children" => [1] }, { "children" => [0] }],
       [{ "children" => [2] }, { "children" => [2] }, {}]].each do |nodes|
        File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "nodes" => nodes))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, /glTF node hierarchy/)
      end
    end
  end

  it "rejects glTF accessors outside their buffer view" do
    bytes = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0].pack("e*")
    uri = "data:application/octet-stream;base64,#{[bytes].pack('m0')}"
    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid.gltf")
      document = {
        "asset" => { "version" => "2.0" },
        "buffers" => [{ "uri" => uri, "byteLength" => bytes.bytesize }],
        "bufferViews" => [{ "buffer" => 0, "byteOffset" => 12, "byteLength" => 12 }],
        "accessors" => [{ "bufferView" => 0, "byteOffset" => -12, "componentType" => 5126, "count" => 1, "type" => "VEC3" }],
        "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }]
      }
      [
        [12, 12, -12, /glTF accessor byte offset/],
        [-12, 12, 0, /glTF buffer view/],
        [12, 24, 0, /glTF buffer view/]
      ].each do |view_offset, view_length, accessor_offset, message|
        document["bufferViews"][0] = { "buffer" => 0, "byteOffset" => view_offset, "byteLength" => view_length }
        document["accessors"][0]["byteOffset"] = accessor_offset
        File.write(path, JSON.generate(document))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, message)
      end
    end
  end

  it "rejects glTF image buffer views outside their buffer" do
    bytes = "image-data"
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack('m0')}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteOffset" => -4, "byteLength" => 4 }],
      "images" => [{ "bufferView" => 0 }], "meshes" => [], "nodes" => []
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid-image.gltf")
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path, load_images: false) }.to raise_error(ArgumentError, /glTF buffer view/)
      document["bufferViews"][0]["byteOffset"] = 0
      document["images"][0]["bufferView"] = -1
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path, load_images: false) }.to raise_error(ArgumentError, /glTF buffer view index/)
    end
  end

  it "applies sparse glTF accessor overrides" do
    bytes = ([0.0] * 9).pack("e*") + [1].pack("C") + [1.0, 2.0, 3.0].pack("e*")
    uri = "data:application/octet-stream;base64,#{[bytes].pack("m0")}"
    path = File.join(Dir.tmpdir, "riggle-sparse.gltf")
    File.write(path, JSON.generate(
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => uri, "byteLength" => bytes.bytesize }],
      "bufferViews" => [
        { "buffer" => 0, "byteOffset" => 36, "byteLength" => 1 },
        { "buffer" => 0, "byteOffset" => 37, "byteLength" => 12 }
      ],
      "accessors" => [{
        "componentType" => 5126, "count" => 3, "type" => "VEC3",
        "sparse" => { "count" => 1, "indices" => { "bufferView" => 0, "componentType" => 5121 }, "values" => { "bufferView" => 1 } }
      }],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }]
    ))

    positions = Riggle.load(path).meshes.first.primitives.first.positions
    expect(positions.map(&:to_a)).to eq([[0.0, 0.0, 0.0], [1.0, 2.0, 3.0], [0.0, 0.0, 0.0]])
  end

  it "rejects external glTF images outside the base directory" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "scene.gltf")
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "images" => [{ "uri" => "../outside.png" }]))

      expect { Riggle.load(path) }.to raise_error(ArgumentError, /image escapes base_dir/)
    end
  end

  it "loads percent-encoded glTF files through a symlinked base directory" do
    Dir.mktmpdir do |directory|
      real = File.join(directory, "real")
      link = File.join(directory, "link")
      Dir.mkdir(real)
      File.symlink(real, link)
      File.binwrite(File.join(real, "caf\u00e9 1.bin"), "data")
      File.binwrite(File.join(real, "base color.png"), "")
      path = File.join(link, "scene.gltf")
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "images" => [{ "uri" => "base%20color.png" }], "textures" => [{ "source" => 0 }],
                                     "materials" => [{ "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => 0 } } }],
                                     "buffers" => [{ "uri" => "caf%C3%A9%201.bin", "byteLength" => 4 }]))

      texture = Riggle.load(path, load_images: false).materials.first.base_color_texture
      expect(texture.path).to eq(File.join(link, "base color.png"))
    end
  end

  it "rejects encoded paths and links that leave the glTF base directory" do
    Dir.mktmpdir do |directory|
      base = File.join(directory, "base")
      Dir.mkdir(base)
      File.binwrite(File.join(directory, "secret.bin"), "data")
      File.symlink(File.join(directory, "secret.bin"), File.join(base, "link.bin"))
      path = File.join(base, "scene.gltf")
      ["..%2Fsecret.bin", "%2e%2e/secret.bin", "link.bin"].each do |uri|
        File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "buffers" => [{ "uri" => uri, "byteLength" => 4 }]))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, /buffer escapes base_dir/)
      end
    end
  end

  it "loads geometry without reading missing images or textures without a source" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "scene.gltf")
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "images" => [{ "uri" => "missing.png" }], "textures" => [{ "source" => 0 }, {}],
                                     "materials" => [0, 1].map { |index| { "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => index } } } }))

      textures = Riggle.load(path, load_images: false).materials.map(&:base_color_texture)
      expect(textures.map { |texture| texture&.path }).to eq([File.join(directory, "missing.png"), nil])
    end
  end

  it "loads geometry and names the images it cannot decode" do
    require "tessel"
    points = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0].pack("e*")
    # No version of Tessel reads arithmetic coding.
    jpeg = "\xFF\xD8\xFF\xC9\0\2".b
    bytes = points + jpeg
    pixel = Dir.mktmpdir { |directory| Tessel::Image.new(1, 1, fill: [1, 2, 3, 255]).write(File.join(directory, "a.png")) && File.binread(File.join(directory, "a.png")) }
    uri = ->(type, data) { "data:#{type};base64,#{[data].pack("m0")}" }
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => uri.call("application/octet-stream", bytes), "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 36 }, { "buffer" => 0, "byteOffset" => 36, "byteLength" => jpeg.bytesize }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 3, "type" => "VEC3" }],
      "images" => [{ "uri" => "bark.jpg" }, { "bufferView" => 1, "name" => "leaf" }, { "uri" => uri.call("image/webp", "RIFF1234WEBP") }, { "uri" => uri.call("image/png", pixel) }],
      "textures" => Array.new(4) { |index| { "source" => index } },
      "materials" => Array.new(4) { |index| { "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => index } } } },
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 }, "material" => 0 }] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "tree.gltf")
      File.binwrite(File.join(directory, "bark.jpg"), jpeg)
      File.write(path, JSON.generate(document))
      scene = nil

      expect { scene = Riggle.load(path) }
        .to output("Riggle: tree.gltf: skipped images that Tessel cannot decode: bark.jpg (JPEG), leaf (JPEG), image 2 (WebP)\n").to_stderr
      expect(scene.meshes.first.primitives.first.positions.length).to eq(3)
      textures = scene.materials.map(&:base_color_texture)
      expect(textures.map { |texture| texture.image&.[](0, 0) }).to eq([nil, nil, nil, [1, 2, 3, 255]])
      expect(textures.map(&:path)).to eq([File.join(directory, "bark.jpg"), nil, nil, nil])
      expect { Riggle.load(path, load_images: false) }.not_to output.to_stderr

      # A normal map, which Riggle::Material leaves out, takes no time to decode.
      document["materials"] = [{ "normalTexture" => { "index" => 0 }, "emissiveTexture" => { "index" => 3 } }]
      File.write(path, JSON.generate(document))
      expect { scene = Riggle.load(path) }.not_to output.to_stderr
      expect(scene.materials.first.emissive_texture.image[0, 0]).to eq([1, 2, 3, 255])

      # A preview needs the base color only, and no more of its pixels than it shows.
      Tessel::Image.new(64, 64, fill: [200, 0, 0, 255]).write(File.join(directory, "bark.jpg"))
      document["materials"] = [{ "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => 0 } }, "emissiveTexture" => { "index" => 3 } }]
      document["materials"][0]["pbrMetallicRoughness"]["metallicRoughnessTexture"] = { "index" => 1 }
      File.write(path, JSON.generate(document))
      expect { scene = Riggle.load(path, preview: 20) }.not_to output.to_stderr
      expect(scene.materials.first.base_color_texture.image.width).to eq(32)
    end
  end

  it "rejects malformed glTF primitives with clear errors" do
    bytes = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0].pack("e*") + [0, 1, 3].pack("C*")
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack('m0')}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 36 }, { "buffer" => 0, "byteOffset" => 36, "byteLength" => 3 }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 3, "type" => "VEC3" },
                      { "bufferView" => 1, "componentType" => 5121, "count" => 3, "type" => "SCALAR" },
                      { "bufferView" => 0, "componentType" => 5126, "count" => 2, "type" => "VEC3" }],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }]
    }
    changes = [
      [/vertex index is out of range/, ->(json) { json["meshes"][0]["primitives"][0]["indices"] = 1 }],
      [/invalid glTF POSITION accessor type: SCALAR/, ->(json) { json["meshes"][0]["primitives"][0]["attributes"]["POSITION"] = 1 }],
      [/no POSITION attribute/, ->(json) { json["meshes"][0]["primitives"][0]["attributes"] = {} }],
      [/NORMAL count does not match POSITION/, ->(json) { json["meshes"][0]["primitives"][0]["attributes"]["NORMAL"] = 2 }],
      [/accessor component type: 5124/, ->(json) { json["accessors"][0]["componentType"] = 5124 }],
      [/accessor type: "VEC5"/, ->(json) { json["accessors"][1]["type"] = "VEC5"; json["meshes"][0]["primitives"][0]["indices"] = 1 }],
      [/primitives is missing/, ->(json) { json["meshes"][0].delete("primitives") }],
      [/byteLength is missing/, ->(json) { json["bufferViews"][0].delete("byteLength") }],
      [/wrong type/, ->(json) { json["meshes"] = 3 }],
      [/wrong type/, ->(json) { json["accessors"][0] = nil }],
      [/invalid glTF accessor count/, ->(json) { json["accessors"][0] = { "componentType" => 5126, "count" => 10**12, "type" => "VEC3" } }]
    ]
    Dir.mktmpdir do |directory|
      path = File.join(directory, "malformed.gltf")
      File.write(path, JSON.generate(document)[0..-3])
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /invalid glTF JSON/)
      File.binwrite(path, "\x89PNG\r\n")
      expect { Riggle.load(path) }.to raise_error(ArgumentError, "malformed.gltf is not an OBJ, glTF, STL, PLY, or 3MF file")
      File.write(path, "\uFEFF\n #{JSON.generate(document)}")
      expect { Riggle.load(path) }.not_to raise_error
      changes.each do |message, change|
        invalid = JSON.parse(JSON.generate(document))
        change.call(invalid)
        File.write(path, JSON.generate(invalid))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, message)
      end
    end
  end

  it "reads every glTF joint and weight set" do
    bytes = [1.0, 2.0, 3.0].pack("e*") + [0, 1, 2, 3].pack("C*") + [4, 5, 6, 7].pack("C*") + [51, 51, 51, 51].pack("C*") + [51, 0, 0, 0].pack("C*")
    accessor = { "componentType" => 5121, "count" => 1, "type" => "VEC4", "bufferView" => 0 }
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack('m0')}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => bytes.bytesize }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 1, "type" => "VEC3" },
                      accessor.merge("byteOffset" => 12), accessor.merge("byteOffset" => 16),
                      accessor.merge("byteOffset" => 20, "normalized" => true), accessor.merge("byteOffset" => 24, "normalized" => true)],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0, "JOINTS_0" => 1, "JOINTS_1" => 2, "WEIGHTS_0" => 3, "WEIGHTS_1" => 4 } }] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "influences.gltf")
      File.write(path, JSON.generate(document))
      primitive = Riggle.load(path).meshes.first.primitives.first
      expect(primitive.joints).to eq([[0, 1, 2, 3, 4, 5, 6, 7]])
      expect(primitive.weights).to eq([[0.2, 0.2, 0.2, 0.2, 0.2, 0.0, 0.0, 0.0]])
    end
  end

  it "loads triangle strips and fans with quantized attributes" do
    bytes = [[0, 0], [1, 0], [0, 1], [1, 1], [0, 2]].flat_map { |x, y| [x, y, 0, 0] }.pack("s<*") + [0, 0, 127, 0].pack("c*") * 5
    document = {
      "asset" => { "version" => "2.0" },
      "extensionsUsed" => ["KHR_mesh_quantization"],
      "extensionsRequired" => ["KHR_mesh_quantization"],
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 40, "byteStride" => 8 }, { "buffer" => 0, "byteOffset" => 40, "byteLength" => 20, "byteStride" => 4 }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5122, "count" => 5, "type" => "VEC3" }, { "bufferView" => 1, "componentType" => 5120, "normalized" => true, "count" => 5, "type" => "VEC3" }],
      "meshes" => [{ "primitives" => [5, 6].map { |mode| { "attributes" => { "POSITION" => 0, "NORMAL" => 1 }, "mode" => mode } } }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "strip.gltf")
      File.write(path, JSON.generate(document))
      strip, fan = Riggle.load(path).meshes.first.primitives
      expect(strip.indices).to eq([0, 1, 2, 1, 3, 2, 2, 3, 4])
      expect(fan.indices).to eq([1, 2, 0, 2, 3, 0, 3, 4, 0])
      expect(strip.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [0, 2, 0]])
      expect(strip.normals.map(&:to_a).uniq).to eq([[0.0, 0.0, 1.0]])

      File.write(path, JSON.generate(document.merge("extensionsRequired" => ["KHR_mesh_quantization", "KHR_draco_mesh_compression"])))
      expect { Riggle.load(path) }.to raise_error(Riggle::UnsupportedError, /KHR_draco_mesh_compression/)
    end
  end

  it "loads glTF points and lines" do
    bytes = [[0, 0, 0], [1, 0, 0], [1, 1, 0]].flatten.pack("e*")
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 36 }],
      "accessors" => [3, 2].map { |count| { "bufferView" => 0, "componentType" => 5126, "count" => count, "type" => "VEC3" } },
      "meshes" => [{ "primitives" => [[0, 0], [1, 1], [2, 0], [3, 0], [4, 0]].map { |mode, accessor| { "attributes" => { "POSITION" => accessor }, "mode" => mode } } }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "lines.gltf")
      File.write(path, JSON.generate(document))
      %i[keep smooth flat].each do |normals|
        primitives = Riggle.load(path, normals: normals).meshes.first.primitives
        expect(primitives.map { |primitive| [primitive.mode, primitive.indices] }).to eq(
          [[:points, [0, 1, 2]], [:lines, [0, 1]], [:lines, [0, 1, 1, 2, 2, 0]], [:lines, [0, 1, 1, 2]], [:triangles, [0, 1, 2]]]
        )
        expect(primitives.map { |primitive| primitive.normals.nil? }).to eq([true] * 4 + [normals == :keep])
      end

      document["meshes"][0]["primitives"][0]["mode"] = 7
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /primitive mode: 7/)
    end
    expect(Riggle::Primitive.new(positions: []).mode).to eq(:triangles)
  end

  it "counts texture coordinates from the top of the image in OBJ files, as in glTF" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "model.obj")
      File.write(path, "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0.25\nvt 0 1\nf 1/1 2/2 3/3\n")
      expect(Riggle.load(path).meshes.first.primitives.first.uvs.map(&:to_a)).to eq([[0.0, 1.0], [1.0, 0.75], [0.0, 0.0]])
    end
  end

  it "applies the UV set and the texture transform of the base color texture" do
    points = [[0, 0, 0], [1, 0, 0], [0, 1, 0]].flatten.pack("e*")
    first = [0.0, 0.0, 1.0, 0.0, 0.0, 1.0].pack("e*")
    second = [0.5, 0.5, 0.5, 0.5, 0.5, 0.5].pack("e*")
    bytes = points + first + second
    document = {
      "asset" => { "version" => "2.0" }, "extensionsRequired" => ["KHR_texture_transform"],
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [[0, 36], [36, 24], [60, 24]].map { |offset, length| { "buffer" => 0, "byteOffset" => offset, "byteLength" => length } },
      "accessors" => %w[VEC3 VEC2 VEC2].each_with_index.map { |type, index| { "bufferView" => index, "componentType" => 5126, "count" => 3, "type" => type } },
      "textures" => [{}],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0, "TEXCOORD_0" => 1, "TEXCOORD_1" => 2 }, "material" => 0 }] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "atlas.gltf")
      uvs = lambda do |mapping|
        File.write(path, JSON.generate(document.merge("materials" => [{ "pbrMetallicRoughness" => { "baseColorTexture" => { "index" => 0, **mapping } } }])))
        Riggle.load(path).meshes.first.primitives.first.uvs.map { |uv| uv.to_a.map { |value| value.round(6) } }
      end
      transform = ->(values) { { "extensions" => { "KHR_texture_transform" => values } } }

      expect(uvs.call({})).to eq([[0, 0], [1, 0], [0, 1]])
      expect(uvs.call("texCoord" => 1)).to eq([[0.5, 0.5]] * 3)
      expect(uvs.call({ "texCoord" => 1 }.merge(transform.call("texCoord" => 0)))).to eq([[0, 0], [1, 0], [0, 1]])
      expect(uvs.call(transform.call("offset" => [0.25, 0.5], "scale" => [2, 4]))).to eq([[0.25, 0.5], [2.25, 0.5], [0.25, 4.5]])
      expect(uvs.call(transform.call("offset" => [0, 1], "rotation" => Math::PI / 2, "scale" => [0.5, 0.25]))).to eq([[0, 1], [0, 0.5], [0.25, 1]])
    end
  end

  it "generates missing glTF normals" do
    points = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 0], [0, 0, 1], [1, 0, 0]]
    bytes = points.flatten.pack("e*") + [0, 1, 2, 0, 2, 1].pack("C*")
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 72 }, { "buffer" => 0, "byteOffset" => 72, "byteLength" => 6 }],
      "accessors" => [0, 36].map { |offset| { "bufferView" => 0, "byteOffset" => offset, "componentType" => 5126, "count" => 3, "type" => "VEC3" } } +
                     [{ "bufferView" => 1, "componentType" => 5121, "count" => 6, "type" => "SCALAR" }],
      "meshes" => [
        { "primitives" => [{ "attributes" => { "POSITION" => 0 } }, { "attributes" => { "POSITION" => 1 } }] },
        { "primitives" => [{ "attributes" => { "POSITION" => 0, "NORMAL" => 1, "COLOR_0" => 0 }, "indices" => 2, "targets" => [{ "POSITION" => 1 }] }] }
      ]
    }
    corner = Riggle::Vec3.new(x: 0, y: 1, z: 1).normalize.to_a
    Dir.mktmpdir do |directory|
      path = File.join(directory, "normals.gltf")
      File.write(path, JSON.generate(document))
      load = ->(normals) { Riggle.load(path, normals: normals).meshes.map(&:primitives) }

      expect(load.call(:keep).first.map(&:normals)).to eq([nil, nil])
      seam, authored = load.call(:smooth)
      expect(seam.map { |primitive| primitive.normals.map(&:to_a) }).to eq([[corner, corner, [0.0, 0.0, 1.0]], [corner, [0.0, 1.0, 0.0], corner]])
      expect(authored.first.normals.map(&:to_a)).to eq(points.last(3))
      expect(load.call(:force_smooth).last.first.normals.map(&:to_a)).to eq([[0.0, 0.0, 0.0]] * 3)

      flat = load.call(:flat).last.first
      expect(flat.normals.map(&:to_a)).to eq([[0.0, 0.0, 1.0]] * 3 + [[0.0, 0.0, -1.0]] * 3)
      expect(flat.positions.map(&:to_a)).to eq(points.values_at(0, 1, 2, 0, 2, 1))
      expect(flat.colors.length).to eq(6)
      expect(flat.indices).to eq([0, 1, 2, 3, 4, 5])
      expect(flat.morph([1.0]).positions[4].to_a).to eq([1.0, 1.0, 0.0])

      document["accessors"][2]["count"] = 5
      File.write(path, JSON.generate(document))
      expect { load.call(:flat) }.to raise_error(ArgumentError, /whole triangles/)
    end
  end

  it "interpolates animation channels and normalizes rotations" do
    channel = Riggle::Channel.new(node_index: 0, path: :translation, times: [0.0, 1.0], values: [[0.0, 0.0, 0.0], [2.0, 0.0, 0.0]])
    animation = Riggle::Animation.new(name: "move", channels: [channel])

    expect(animation.sample(0.5)[0][:translation]).to eq([1.0, 0.0, 0.0])
  end

  it "uses spherical interpolation for rotations" do
    channel = Riggle::Channel.new(
      node_index: 0,
      path: :rotation,
      times: [0.0, 1.0],
      values: [[0.0, 0.0, 0.0, 1.0], [0.0, 0.0, Math.sin(Math::PI / 3), Math.cos(Math::PI / 3)]]
    )

    result = channel.sample(0.5)
    expect(result[0]).to be_within(1e-12).of(0.0)
    expect(result[1]).to be_within(1e-12).of(0.0)
    expect(result[2]).to be_within(1e-12).of(0.5)
    expect(result[3]).to be_within(1e-12).of(Math.cos(Math::PI / 6))
  end

  it "interpolates cubic spline channels" do
    channel = Riggle::Channel.new(
      node_index: 0,
      path: :translation,
      times: [0.0, 1.0],
      values: [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [2.0, 0.0, 0.0],
               [0.0, 0.0, 0.0], [2.0, 0.0, 0.0], [0.0, 0.0, 0.0]],
      interpolation: "CUBICSPLINE"
    )

    expect(channel.sample(0.5).first).to be_within(1e-10).of(1.25)
  end

  it "loads glTF animations, skins, and vertex skin attributes" do
    times = [0.0, 1.0].pack("e*")
    translations = [0.0, 0.0, 0.0, 2.0, 0.0, 0.0].pack("e*")
    inverse_bind = [1.0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1].pack("e*")
    buffers = [times, translations, inverse_bind]
    uris = buffers.map { |value| "data:application/octet-stream;base64,#{[value].pack("m0")}" }
    path = File.join(Dir.tmpdir, "riggle-animation.gltf")
    File.write(path, JSON.generate(
      "asset" => { "version" => "2.0" },
      "buffers" => buffers.each_with_index.map { |value, index| { "uri" => uris[index], "byteLength" => value.bytesize } },
      "bufferViews" => buffers.each_index.map { |index| { "buffer" => index, "byteLength" => buffers[index].bytesize } },
      "accessors" => [
        { "bufferView" => 0, "componentType" => 5126, "count" => 2, "type" => "SCALAR" },
        { "bufferView" => 1, "componentType" => 5126, "count" => 2, "type" => "VEC3" },
        { "bufferView" => 2, "componentType" => 5126, "count" => 1, "type" => "MAT4" }
      ],
      "nodes" => [{ "children" => [], "translation" => [0, 0, 0], "rotation" => [0, 0, 0, 1], "scale" => [1, 1, 1] }],
      "skins" => [{ "joints" => [0], "inverseBindMatrices" => 2, "skeleton" => 0 }],
      "animations" => [{ "name" => "move", "samplers" => [{ "input" => 0, "output" => 1 }], "channels" => [{ "sampler" => 0, "target" => { "node" => 0, "path" => "translation" } }] }]
    ))

    scene = Riggle.load(path)

    expect(scene.skins.first.inverse_bind_matrices.first.transform(Riggle::Vec3.new(x: 1, y: 2, z: 3)).to_a).to eq([1.0, 2.0, 3.0])
    expect(scene.animations.first.sample(0.5)[0][:translation]).to eq([1.0, 0.0, 0.0])
  end

  it "morphs primitives with animated glTF weights" do
    floats = [0.0, 0.0, 0.0] + [0.0, 0.0, 1.0] + [2.0, 0.0, 0.0] + [0.0, 1.0, -1.0] + [0.0, 4.0, 0.0] + [0.0, 1.0] + [0.0, 0.5, 1.0, 0.5]
    bytes = floats.pack("e*")
    vector = { "bufferView" => 0, "componentType" => 5126, "count" => 1, "type" => "VEC3" }
    document = {
      "asset" => { "version" => "2.0" },
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack('m0')}", "byteLength" => bytes.bytesize }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => bytes.bytesize }],
      "accessors" => Array.new(5) { |index| vector.merge("byteOffset" => index * 12) } + [
        { "bufferView" => 0, "byteOffset" => 60, "componentType" => 5126, "count" => 2, "type" => "SCALAR" },
        { "bufferView" => 0, "byteOffset" => 68, "componentType" => 5126, "count" => 4, "type" => "SCALAR" }
      ],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0, "NORMAL" => 1 }, "targets" => [{ "POSITION" => 2, "NORMAL" => 3 }, { "POSITION" => 4 }] }] }],
      "nodes" => [{ "mesh" => 0 }],
      "animations" => [{ "samplers" => [{ "input" => 5, "output" => 6 }],
                         "channels" => [{ "sampler" => 0, "target" => { "node" => 0, "path" => "weights" } }, { "sampler" => 0, "target" => { "path" => "pointer" } }] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "morph.gltf")
      File.write(path, JSON.generate(document))
      scene = Riggle.load(path)
      node = scene.nodes.first
      primitive = node.mesh.primitives.first
      expect(primitive.morph(node.weights).positions.first.to_a).to eq([0.0, 0.0, 0.0])

      pose = scene.animations.first.sample(1.0)
      expect(scene.animations.first.sample(0.5)).to eq(0 => { weights: [0.5, 0.5] })
      morphed = primitive.morph(scene.apply_pose!(pose).nodes.first.weights)
      expect(morphed.positions.first.to_a).to eq([2.0, 2.0, 0.0])
      expect(morphed.normals.first.to_a).to eq([0.0, 1.0, 0.0])
      expect(primitive.positions.first.to_a).to eq([0.0, 0.0, 0.0])
      expect(node.mesh.weights).to eq([0.0, 0.0])
      expect { primitive.morph([1.0]) }.to raise_error(ArgumentError, /morph weights/)

      document["accessors"][6]["count"] = 3
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /animation output count/)
    end
  end

  it "triangulates a quad without a degenerate triangle and keeps omitted UVs empty" do
    path = File.join(Dir.tmpdir, "riggle-quad.obj")
    File.write(path, <<~OBJ)
      v 0 0 0
      v 1 0 0
      v 1 1 0
      v 0 1 0
      vn 0 0 1
      f 1//1 2//1 3//1 4//1
    OBJ
    primitive = Riggle.load(path).meshes.first.primitives.first
    expect(primitive.indices).to eq([0, 1, 2, 0, 2, 3])
    expect(primitive.uvs).to be_nil
    expect(primitive.normals.map(&:to_a)).to eq([[0.0, 0.0, 1.0]] * 4)
  end

  it "tells relative OBJ indices apart and shares equal corners" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "relative.obj")
      File.write(path, "v 0 0 0\nv 1 0 0\nv 0 1 0\nf -3 -2 -1\nv 0 0 5\nf -3 -2 -1\nf 1/ 2// 3\n")
      primitive = Riggle.load(path).meshes.first.primitives.first

      expect(primitive.indices).to eq([0, 1, 2, 1, 2, 3, 0, 1, 2])
      expect(primitive.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 5]])
    end
  end

  it "reads OBJ and MTL files that are not UTF-8 or start with a byte order mark" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "model.obj")
      obj = "mtllib model.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl caf\u00e9\nf 1 2 3\n"
      mtl = "newmtl caf\u00e9\nKd 0.5 0.25 0\n"
      [->(text) { text.encode("ISO-8859-1") }, ->(text) { "\uFEFF#{text}" }].each do |encode|
        File.binwrite(path, encode.call(obj))
        File.binwrite(File.join(directory, "model.mtl"), encode.call(mtl))
        primitive = Riggle.load(path).meshes.first.primitives.first
        expect(primitive.material.name).to eq("caf\u00e9")
        expect(primitive.material.base_color_factor).to eq([0.5, 0.25, 0.0, 1])
      end
    end
  end

  it "reads MTL opacity, emission, and texture options in any order" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "model.obj")
      File.write(path, "mtllib first.mtl second.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl glass\nf 1 2 3\nusemtl lamp\nf 1 2 3\n")
      File.write(File.join(directory, "first.mtl"), "d 0.1\nnewmtl glass\nd 0.5\nKd 1 0 0\nmap_Kd -s 1 1.5 1 -clamp on my glass.png\n")
      File.write(File.join(directory, "second.mtl"), "newmtl lamp\nTr 0.25\nKe 3 2 1\n")
      glass, lamp = Riggle.load(path).meshes.first.primitives.map(&:material)

      expect(glass.base_color_factor).to eq([1.0, 0.0, 0.0, 0.5])
      expect(glass.base_color_texture.path).to eq(File.join(directory, "my glass.png"))
      expect(lamp.base_color_factor.last).to eq(0.75)
      expect(lamp.emissive).to eq([3.0, 2.0, 1.0])

      File.write(File.join(directory, "second.mtl"), "newmtl lamp\nKd 0.5\nd -halo 0.75\nKe 2\nd\n")
      lamp = Riggle.load(path).materials.last
      expect([lamp.base_color_factor, lamp.emissive]).to eq([[0.5, 0.5, 0.5, 0.75], [2.0, 2.0, 2.0]])
    end
  end

  it "gives every face its own normal in flat mode" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "corner.obj")
      File.write(path, <<~OBJ)
        v 0 0 0
        v 1 0 0
        v 1 1 0
        v 0 1 0
        v 0 0 1
        vt 0 0
        vt 1 1
        f 1/1 2/2 3/1 4/2
        f 1/1 5/2 2/1
      OBJ
      [true, false].each do |triangulate|
        primitive = Riggle.load(path, normals: :flat, triangulate: triangulate).meshes.first.primitives.first
        quad = triangulate ? 6 : 4
        expect(primitive.normals.map(&:to_a)).to eq([[0.0, 0.0, 1.0]] * quad + [[0.0, 1.0, 0.0]] * 3)
        expect(primitive.indices).to eq((0...quad + 3).to_a)
        expect(primitive.positions.last(3).map(&:to_a)).to eq([[0.0, 0.0, 0.0], [0.0, 0.0, 1.0], [1.0, 0.0, 0.0]])
        expect(primitive.uvs.last(3).map(&:to_a)).to eq([[0.0, 1.0], [1.0, 0.0], [0.0, 1.0]])
      end
    end
  end

  it "smooths normals across UV, normal, and material seams" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "seam.obj")
      File.write(path, <<~OBJ)
        v 0 0 0
        v 1 0 0
        v 0 1 0
        v 0 0 1
        vt 0 0
        vt 1 1
        vn 0 0 1
        vn 0 1 0
        f 1/1/1 2/1/1 3/1/1
        usemtl other
        f 1/2/2 4/2/2 2/2/2
      OBJ
      faces = Riggle.load(path, normals: :force_smooth).meshes.first.primitives
      corner = Riggle::Vec3.new(x: 0, y: 1, z: 1).normalize.to_a
      expect(faces.map { |primitive| primitive.normals.first.to_a }).to eq([corner, corner])
      expect(faces.first.normals.last.to_a).to eq([0.0, 0.0, 1.0])

      File.write(path, File.read(path).gsub(%r{^(f.*)$}) { |line| line.gsub(%r{/\d(?=\s|$)}, "") })
      expect(Riggle.load(path, normals: :smooth).meshes.first.primitives.map { |primitive| primitive.normals.first.to_a }).to eq([corner, corner])
    end
  end

  it "applies sampled translations and loops at the animation duration" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 1, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])
    channel = Riggle::Channel.new(node_index: 0, path: :translation, times: [0.0, 1.0], values: [[0.0, 0.0, 0.0], [2.0, 0.0, 0.0]])
    scene.apply_pose!(Riggle::Animation.new(name: "move", channels: [channel]).sample(1.5, loop: true))
    expect(scene.world_matrix(0).transform(Riggle::Vec3.new(x: 0, y: 0, z: 0)).to_a).to eq([1.0, 0.0, 0.0])
  end

  it "loops all channels over the animation duration" do
    short, long = [1.0, 2.0].each_with_index.map do |duration, index|
      Riggle::Channel.new(node_index: index, path: :translation, times: [0.0, duration], values: [[0.0, 0.0, 0.0], [duration, 0.0, 0.0]])
    end
    pose = Riggle::Animation.new(name: "walk", channels: [short, long]).sample(3.5, loop: true)

    expect(pose.transform_values { |values| values[:translation].first }).to eq(0 => 1.0, 1 => 1.5)
  end

  describe "mixing animations" do
    let(:scene) do
      build = ->(**values) { Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 5, z: 0), **values) }
      Riggle::Scene.new(nodes: [build.call(children: [1]), build.call(weights: [0.2, 0.4])])
    end
    let(:quarter) { [0, 0, Math.sqrt(0.5), Math.sqrt(0.5)] }
    let(:walk) { { 0 => { translation: [2, 5, 0], rotation: quarter } } }
    let(:nod) { { 0 => { rotation: [0, 0, 0, -1] }, 1 => { translation: [0, 1, 0], weights: [1.0, 0.0] } } }

    it "blends every value that either pose moves" do
      pose = scene.blend_poses(walk, nod, 0.25)

      expect(pose[0][:translation]).to eq([1.5, 5.0, 0.0])
      expect(2 * Math.atan2(pose[0][:rotation][2], pose[0][:rotation][3])).to be_within(1e-12).of(Math::PI / 2 * 0.75)
      expect(pose[1][:translation]).to eq([0.0, 4.0, 0.0])
      expect(pose[1][:weights].map { |weight| weight.round(12) }).to eq([0.4, 0.3])
      expect(walk).to eq(0 => { translation: [2, 5, 0], rotation: quarter })
    end

    it "reaches both ends and accepts weights past them, as an unfinished fade has" do
      positions = [-1, 0, 1, 1.5].map { |weight| scene.blend_poses(walk, nod, weight)[0][:translation] }

      expect(positions).to eq([[2, 5, 0], [2, 5, 0], [0, 5, 0], [0, 5, 0]])
      expect { scene.blend_poses(walk, nod, Float::NAN) }.to raise_error(ArgumentError, /weight/)
      expect { scene.blend_poses(walk, { 2 => { translation: [0, 0, 0] } }, 0) }.to raise_error(ArgumentError, /node/)
    end

    it "mixes with the loaded pose, not with the last one, and returns to it" do
      scene.apply_pose!(walk)
      scene.nodes[1].translation.y = 9

      expect(scene.blend_poses(walk, {}, 0.5)[0][:translation]).to eq([1.0, 5.0, 0.0])
      scene.reset_pose!
      expect(scene.nodes.map { |node| node.translation.to_a }).to eq([[0, 5, 0], [0, 5, 0]])
      expect(scene.world_matrix(1).transform(Riggle::Vec3.new(x: 1, y: 0, z: 0)).to_a).to eq([1.0, 10.0, 0.0])
    end
  end

  it "rejects invalid scene node indices" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 1, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])

    [-1, 1].each do |index|
      expect { scene.world_matrix(index) }.to raise_error(ArgumentError, /node/)
      expect { scene.apply_pose!(index => { translation: [1, 2, 3] }) }.to raise_error(ArgumentError, /node/)
    end
    expect(node.translation.to_a).to eq([0, 0, 0])
  end

  it "distinguishes nodes with equal contents when finding their parents" do
    build = lambda do |x, children|
      Riggle::Node.new(children: children, translation: Riggle::Vec3.new(x: x, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 1, y: 1, z: 1))
    end
    scene = Riggle::Scene.new(nodes: [build.call(10, [2]), build.call(20, [3]), build.call(1, []), build.call(1, [])])

    expect([2, 3].map { |index| scene.world_matrix(index)[0, 3] }).to eq([11.0, 21.0])
    expect(scene.nodes.last(2).map { |node| scene.world_matrix(node)[0, 3] }).to eq([11.0, 21.0])
  end

  it "computes the world matrices of all nodes at once" do
    offset = ->(x) { Riggle::Vec3.new(x: x, y: 0, z: 0) }
    scene = Riggle::Scene.new(nodes: [Riggle::Node.new(translation: offset.call(1)), Riggle::Node.new(children: [0, 2], translation: offset.call(10)), Riggle::Node.new(scale: Riggle::Vec3.new(x: 2, y: 2, z: 2))])

    expect(scene.world_matrices.map(&:values)).to eq([0, 1, 2].map { |index| scene.world_matrix(index).values })
    expect(scene.world_matrices.map { |matrix| matrix[0, 3] }).to eq([11.0, 10.0, 10.0])
  end

  it "visits the placed meshes of one scene" do
    document = {
      "asset" => { "version" => "2.0" },
      "meshes" => %w[day lamp moon body].map { |name| { "name" => name, "primitives" => [] } },
      "nodes" => [
        { "mesh" => 0 },
        { "translation" => [5, 0, 0], "children" => [2, 3] },
        { "mesh" => 1, "translation" => [1, 0, 0], "children" => [4] },
        { "mesh" => 2 },
        { "mesh" => 3, "skin" => 0, "translation" => [9, 0, 0] }
      ],
      "skins" => [{ "joints" => [1] }],
      "scenes" => [{ "name" => "day", "nodes" => [0] }, { "name" => "night", "nodes" => [1] }, { "name" => "empty" }],
      "scene" => 1
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "scenes.gltf")
      File.write(path, JSON.generate(document))
      scene = Riggle.load(path)
      placed = ->(*arguments) { scene.each_mesh(*arguments).map { |mesh, matrix, node| [mesh.name, matrix[0, 3], scene.nodes.index { |other| other.equal?(node) }] } }

      expect(scene.default_scene.name).to eq("night")
      expect(placed.call).to eq([["lamp", 6.0, 2], ["body", 0.0, 4], ["moon", 5.0, 3]])
      expect(placed.call(scene.scenes[0])).to eq([["day", 0.0, 0]])
      expect(placed.call(scene.scenes[2])).to eq([])

      File.write(path, JSON.generate(document.reject { |key,| %w[scene scenes].include?(key) }))
      expect(Riggle.load(path).each_mesh.map { |mesh,| mesh.name }).to eq(%w[day lamp body moon])

      File.write(path, JSON.generate(document.merge("scene" => 3)))
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /scene index/)

      File.write(path.sub("gltf", "obj"), "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
      expect(Riggle.load(path.sub("gltf", "obj")).each_mesh.map { |mesh, matrix, node| [mesh.name, matrix.values, node] }).to eq([["scenes.obj", Riggle::Mat4.identity.values, nil]])
    end
  end

  it "leaves out hidden nodes and what is below them, except for cameras" do
    hide = ->(value) { { "extensions" => { "KHR_node_visibility" => { "visible" => value } } } }
    bytes = [0, 0, 0, 1, 0, 0, 0, 1, 0].pack("e*")
    document = {
      "asset" => { "version" => "2.0" }, "extensionsRequired" => ["KHR_node_visibility"],
      "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => 36 }],
      "bufferViews" => [{ "buffer" => 0, "byteLength" => 36 }],
      "accessors" => [{ "bufferView" => 0, "componentType" => 5126, "count" => 3, "type" => "VEC3" }],
      "extensions" => { "KHR_lights_punctual" => { "lights" => [{ "type" => "point" }] } },
      "cameras" => [{ "type" => "perspective", "perspective" => { "yfov" => 1, "znear" => 0.1 } }],
      "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 } }] }],
      "nodes" => [{ "mesh" => 0, "children" => [1, 2], **hide.call(false) },
                  { "mesh" => 0, "translation" => [5, 0, 0], **hide.call(true) },
                  { "camera" => 0, "extensions" => { "KHR_lights_punctual" => { "light" => 0 } } },
                  { "mesh" => 0, "translation" => [9, 0, 0] }]
    }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "hidden.gltf")
      File.write(path, JSON.generate(document))
      scene = Riggle.load(path)
      corners = -> { scene.world_primitives.map { |primitive| primitive.positions.first.x } }

      expect(scene.nodes.map(&:hidden)).to eq([true, false, false, false])
      expect(corners.call).to eq([9.0])
      expect(scene.bounds.to_a.map(&:x)).to eq([9.0, 10.0])
      expect([scene.lights.length, scene.cameras.length]).to eq([0, 1])

      scene.nodes[0].hidden = false
      scene.nodes[3].hidden = true
      expect(corners.call).to eq([0.0, 5.0])
      expect(scene.lights.length).to eq(1)
    end
  end

  it "loads files that require unknown material extensions with a warning" do
    document = { "asset" => { "version" => "2.0" }, "extensionsRequired" => ["KHR_materials_clearcoat"], "nodes" => [{ "name" => "car" }] }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "car.gltf")
      File.write(path, JSON.generate(document))
      expect { expect(Riggle.load(path).nodes.first.name).to eq("car") }.to output("Riggle: car.gltf: ignored material extensions: KHR_materials_clearcoat\n").to_stderr

      File.write(path, JSON.generate(document.merge("extensionsRequired" => %w[KHR_materials_clearcoat KHR_draco_mesh_compression])))
      expect { Riggle.load(path) }.to raise_error(Riggle::UnsupportedError, /supported: KHR_draco_mesh_compression\z/)
    end
  end

  it "reads OBJ files that number missing attributes or use UTF-16" do
    text = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1/1/1 2/2/2 3/3/3\n"
    Dir.mktmpdir do |directory|
      path = File.join(directory, "model.obj")
      [text, "\uFEFF#{text}".encode(Encoding::UTF_16BE), "\uFEFF#{text}".encode(Encoding::UTF_16LE)].each do |bytes|
        File.binwrite(path, bytes)
        primitive = Riggle.load(path).meshes.first.primitives.first
        expect([primitive.positions.length, primitive.indices, primitive.uvs, primitive.normals]).to eq([3, [0, 1, 2], nil, nil])
      end
      File.write(path, "vt 0 0\n#{text}")
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /out of range/)
    end
  end

  it "reads the lines and points of OBJ files" do
    vertices = "v 0 0 0 1 0 0\nv 1 0 0 0 1 0\nv 1 1 0 0 0 1\n"
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sketch.obj")
      shapes = lambda do |text, **options|
        File.write(path, vertices + text)
        Riggle.load(path, **options).meshes.first.primitives
      end

      expect(shapes.call("usemtl ink\nl 1 2 3\nl -1 -3\np 2\nf 1 2 3\n", normals: :smooth).map { |shape| [shape.mode, shape.material.name, shape.indices, shape.normals&.length] })
        .to eq([[:lines, "ink", [0, 1, 1, 2, 2, 0], nil], [:points, "ink", [0], nil], [:triangles, "ink", [0, 1, 2], 3]])
      cloud = shapes.call("", normals: :flat).first
      expect([cloud.mode, cloud.indices, cloud.positions.last.to_a, cloud.colors.first.to_a]).to eq([:points, [0, 1, 2], [1, 1, 0], [1, 0, 0, 1]])
      expect { shapes.call("l 1 4\n") }.to raise_error(ArgumentError, /out of range/)
    end
  end

  it "bounds the vertices that a primitive draws" do
    positions = [[-1, 2, 0], [3, 0, 1], [0, 1, -5], [100, 100, 100]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    bounds = Riggle::Primitive.new(positions: positions, indices: [0, 1, 2, 2, 1, 0]).bounds

    expect([bounds.min, bounds.max].map(&:to_a)).to eq([[-1, 0, -5], [3, 2, 1]])
    expect(bounds.center.to_a).to eq([1.0, 1.0, -2.0])
    expect(bounds.radius).to be_within(1e-12).of(Math.sqrt(14))
    expect(Riggle::Primitive.new(positions: positions).bounds.max.to_a).to eq([100, 100, 100])
    expect(Riggle::Primitive.new(positions: [], indices: []).bounds).to be_nil
  end

  it "bounds a scene as it is placed, morphed, and skinned" do
    vec = ->(*values) { Riggle::Vec3.new(x: values[0], y: values[1], z: values[2]) }
    primitive = lambda do |**options|
      Riggle::Primitive.new(positions: [vec.call(0, 0, 0), vec.call(1, 0, 0), vec.call(0, 1, 0)], indices: [0, 1, 2], **options)
    end
    target = Riggle::MorphTarget.new(positions: [vec.call(0, 0, 0), vec.call(0, 0, 0), vec.call(0, 4, 0)])
    meshes = [primitive.call, primitive.call(targets: [target]), primitive.call(joints: [[0]] * 3, weights: [[1.0]] * 3)].map { |part| Riggle::Mesh.new(primitives: [part]) }
    turn = Riggle::Quat.new(x: 0, y: 0, z: Math.sqrt(0.5), w: Math.sqrt(0.5))
    nodes = [
      Riggle::Node.new(mesh: meshes[0], translation: vec.call(10, 0, 0), rotation: turn),
      Riggle::Node.new(mesh: meshes[1], weights: [0.5]),
      Riggle::Node.new(mesh: meshes[2], skin: 0, translation: vec.call(50, 0, 0)),
      Riggle::Node.new(translation: vec.call(0, 0, -7))
    ]
    scene = Riggle::Scene.new(meshes: meshes, nodes: nodes, skins: [Riggle::Skin.new(joints: [3])])
    range = ->(*visible) { scene.bounds(Riggle::SubScene.new(nodes: visible)).to_a.map { |corner| corner.to_a.map { |value| value.round(9) } } }

    expect(range.call(0)).to eq([[9, 0, 0], [10, 1, 0]])
    expect(range.call(1)).to eq([[0, 0, 0], [1, 3, 0]])
    expect(range.call(2)).to eq([[0, 0, -7], [1, 1, -7]])
    expect(range.call(0, 1, 2)).to eq([[0, 0, -7], [10, 3, 0]])
    expect(scene.bounds).to eq(scene.bounds(Riggle::SubScene.new(nodes: [0, 1, 2])))
    expect(scene.bounds(Riggle::SubScene.new(nodes: []))).to be_nil
    expect(Riggle::Scene.new(meshes: meshes.first(1)).bounds.max.to_a).to eq([1, 1, 0])
  end

  it "returns the primitives of a posed scene in world space" do
    vec = ->(*values) { Riggle::Vec3.new(x: values[0], y: values[1], z: values[2]) }
    primitive = lambda do |**options|
      Riggle::Primitive.new(positions: [vec.call(0, 0, 0), vec.call(1, 0, 0), vec.call(0, 1, 0)], indices: [0, 1, 2], **options)
    end
    slope = vec.call(1, 0, 1).normalize
    lift = Riggle::MorphTarget.new(positions: [vec.call(0, 0, 4)] * 3)
    parts = [
      primitive.call(normals: [slope] * 3, joints: [[1, 0]] * 3, weights: [[0.5, 0.5]] * 3),
      primitive.call(targets: [lift]),
      primitive.call(normals: [vec.call(0, 0, 1)] * 3, joints: [[0]] * 3, weights: [[1.0]] * 3),
      primitive.call(joints: [[1]] * 3, weights: [[1.0]] * 3)
    ]
    nodes = [
      Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [parts[0]]), translation: vec.call(5, 0, 0), scale: vec.call(-2, 1, 1)),
      Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [parts[1]]), weights: [0.5]),
      Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [parts[2]]), skin: 0, translation: vec.call(50, 0, 0)),
      Riggle::Node.new(rotation: Riggle::Quat.new(x: 0, y: 0, z: Math.sqrt(0.5), w: Math.sqrt(0.5))),
      Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [parts[3]]), skin: 0)
    ]
    scene = Riggle::Scene.new(nodes: nodes, skins: [Riggle::Skin.new(joints: [3])])
    points = ->(vectors) { vectors.map { |vector| vector.to_a.map { |value| value.round(9) } } }
    placed = ->(*visible) { scene.world_primitives(Riggle::SubScene.new(nodes: visible)) }

    mirrored = placed.call(0).first
    expect(points.call(mirrored.positions)).to eq([[5, 0, 0], [3, 0, 0], [5, 1, 0]])
    expect(points.call(mirrored.normals).first).to eq([-1 / Math.sqrt(5), 0, 2 / Math.sqrt(5)].map { |value| value.round(9) })
    expect(mirrored.indices).to eq([0, 2, 1])
    expect(points.call(placed.call(1).first.positions)).to eq([[0, 0, 2], [1, 0, 2], [0, 1, 2]])
    skinned = placed.call(2).first
    expect(points.call(skinned.positions)).to eq([[0, 0, 0], [0, 1, 0], [-1, 0, 0]])
    expect(points.call(Riggle::Skinning.apply(skinned, nil, scene))).to eq(points.call(skinned.positions))
    expect { placed.call(4) }.to raise_error(ArgumentError, /joint index/)
    expect(placed.call(0, 1, 2).length).to eq(3)
    expect(parts[0].indices).to eq([0, 1, 2])
    expect(Riggle::Scene.new(meshes: [Riggle::Mesh.new(primitives: [parts[1]])]).world_primitives).to eq([parts[1]])
  end

  it "places glTF cameras with their nodes" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "cameras.gltf")
      document = {
        "asset" => { "version" => "2.0" },
        "cameras" => [{ "name" => "main", "type" => "perspective", "perspective" => { "yfov" => 0.8, "aspectRatio" => 1.5, "znear" => 0.1 } },
                      { "type" => "orthographic", "orthographic" => { "xmag" => 4, "ymag" => 3, "znear" => 1, "zfar" => 9 } }],
        "nodes" => [{ "translation" => [1, 2, 3], "scale" => [2, 2, 2], "children" => [1] },
                    { "camera" => 0, "translation" => [0, 0, 1], "rotation" => [0, Math.sqrt(0.5), 0, Math.sqrt(0.5)] },
                    { "camera" => 1 }],
        "scenes" => [{ "nodes" => [0] }, { "nodes" => [2, 0] }]
      }
      File.write(path, JSON.generate(document))
      scene = Riggle.load(path)
      main, *others = scene.cameras

      expect(others).to be_empty
      expect(main.to_h.slice(:name, :type, :fov, :aspect, :near, :far)).to eq(name: "main", type: :perspective, fov: 0.8, aspect: 1.5, near: 0.1, far: nil)
      expect(main.position.to_a).to eq([1, 2, 5])
      expect((main.target - main.position).normalize.to_a.map { |value| value.round(9) }).to eq([-1, 0, 0])
      expect(main.up.to_a.map { |value| value.round(9) }).to eq([0, 1, 0])

      flat = scene.cameras(scene.scenes.last).first
      expect([flat.type, flat.fov, flat.width, flat.height, flat.far]).to eq([:orthographic, nil, 8, 6, 9])

      scene.apply_pose!(0 => { translation: [0, 0, 0] })
      expect(scene.cameras.first.position.to_a).to eq([0, 0, 2])

      document["nodes"][2]["camera"] = 2
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /glTF camera index/)
    end
  end

  it "places glTF lights with their nodes" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "lights.gltf")
      lights = [{ "type" => "directional" }, { "name" => "lamp", "type" => "spot", "color" => [1, 0.5, 0], "intensity" => 40, "range" => 9, "spot" => { "outerConeAngle" => 0.6 } },
                { "type" => "point" }]
      light = ->(index) { { "extensions" => { "KHR_lights_punctual" => { "light" => index } } } }
      document = {
        "asset" => { "version" => "2.0" },
        "extensionsUsed" => ["KHR_lights_punctual"], "extensionsRequired" => ["KHR_lights_punctual"],
        "extensions" => { "KHR_lights_punctual" => { "lights" => lights } },
        "nodes" => [{ "translation" => [1, 2, 3], "scale" => [2, 2, 2], "children" => [1] },
                    { "translation" => [0, 0, 1], "rotation" => [0, Math.sqrt(0.5), 0, Math.sqrt(0.5)], **light.call(1) }, light.call(0), light.call(2)],
        "scenes" => [{ "nodes" => [0, 2] }, { "nodes" => [3] }]
      }
      File.write(path, JSON.generate(document))
      scene = Riggle.load(path)
      lamp, sun = scene.lights

      expect(lamp.to_h.except(:matrix)).to eq(name: "lamp", type: :spot, color: [1, 0.5, 0], intensity: 40, range: 9, inner_angle: 0.0, outer_angle: 0.6)
      expect(lamp.position.to_a).to eq([1, 2, 5])
      expect(lamp.direction.to_a.map { |value| value.round(9) }).to eq([-1, 0, 0])
      expect(sun.to_h.except(:matrix)).to eq(name: nil, type: :directional, color: [1.0, 1.0, 1.0], intensity: 1.0, range: nil, inner_angle: nil, outer_angle: nil)
      expect(sun.direction.to_a).to eq([0, 0, -1])
      expect(scene.lights(scene.scenes.last).map(&:type)).to eq([:point])

      { light.call(3) => /glTF light index/, { "extensions" => { "KHR_lights_punctual" => {} } } => /glTF light index/ }.each do |node, message|
        File.write(path, JSON.generate(document.merge("nodes" => [node, {}, {}, {}])))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, message)
      end
      lights.first["type"] = "area"
      File.write(path, JSON.generate(document))
      expect { Riggle.load(path) }.to raise_error(ArgumentError, /glTF light type: "area"/)
    end
  end

  it "reads the metal, roughness, and emission of glTF materials" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "materials.gltf")
      materials = [
        { "pbrMetallicRoughness" => { "metallicFactor" => 0, "roughnessFactor" => 0.25, "metallicRoughnessTexture" => { "index" => 0 } }, "emissiveFactor" => [1, 1, 1], "emissiveTexture" => { "index" => 0 } },
        { "emissiveFactor" => [1, 0.5, 0], "extensions" => { "KHR_materials_emissive_strength" => { "emissiveStrength" => 4 } } }
      ]
      File.binwrite(File.join(directory, "image.png"), "")
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "extensionsRequired" => ["KHR_materials_emissive_strength"],
                                     "images" => [{ "uri" => "image.png" }], "textures" => [{ "source" => 0 }], "materials" => materials))
      textured, lamp = Riggle.load(path, load_images: false).materials

      expect([textured.metallic, textured.roughness, textured.emissive]).to eq([0, 0.25, [1, 1, 1]])
      expect([textured.metallic_roughness_texture, textured.emissive_texture].map(&:path)).to all(end_with("image.png"))
      expect([lamp.metallic, lamp.roughness, lamp.emissive]).to eq([1, 1, [4, 2, 0]])
      expect([lamp.metallic_roughness_texture, lamp.emissive_texture]).to eq([nil, nil])
    end
  end

  it "decodes the normal map of a glTF material when it is read" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "relief.gltf")
      File.binwrite(File.join(directory, "relief.png"), Tessel::PNG.encode(Tessel::Image.new(1, 1, fill: "#8080ff"), level: 0))
      File.binwrite(File.join(directory, "relief.webp"), "RIFF1234WEBP")
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "images" => [{ "uri" => "relief.png" }, { "uri" => "relief.webp" }],
                                     "textures" => [{ "source" => 0 }, { "source" => 1 }],
                                     "materials" => [{ "normalTexture" => { "index" => 0, "scale" => 0.5 } }, { "normalTexture" => { "index" => 1 } }, {}]))
      relief, unknown, plain = Riggle.load(path).materials

      expect(relief.normal_texture.inspect.length).to be < 1000
      # The file goes into a GLB as it is.
      expect(relief.normal_texture.encoded).to eq(File.binread(File.join(directory, "relief.png")))
      dotted = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 0, y: 0, z: 0)], mode: :points, material: relief)
      copy = File.join(directory, "copy.glb")
      Riggle::GLB.write(copy, [dotted])
      expect(File.binread(copy)).to include(relief.normal_texture.encoded)
      expect([relief.normal_texture.image[0, 0], relief.normal_scale]).to eq([[128, 128, 255, 255], 0.5])
      expect { expect(unknown.normal_texture.image).to be_nil }.to output(/skipped an image.*relief\.webp/).to_stderr
      expect([unknown.normal_scale, plain.normal_texture, plain.normal_scale]).to eq([1.0, nil, nil])
      expect(Riggle.load(path, preview: 64).materials.first.normal_texture).to be_nil
      expect(Riggle.load(path, load_images: false).materials.first.normal_texture.to_h).to eq(path: File.join(directory, "relief.png"), image: nil)
    end
  end

  it "explains wrong values and damaged images of glTF materials" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "materials.gltf")
      File.binwrite(File.join(directory, "image.png"), Tessel::PNG.encode(Tessel::Image.new(2, 2))[0, 40])
      { { "pbrMetallicRoughness" => { "baseColorFactor" => [1, 1, 1] } } => /baseColorFactor must be 4 numbers/, { "emissiveFactor" => 1 } => /emissiveFactor must be 3 numbers/,
        { "pbrMetallicRoughness" => { "roughnessFactor" => "1" } } => /roughnessFactor must be a number/, { "emissiveTexture" => { "index" => 0 } } => /\Aimage\.png: / }.each do |material, message|
        File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "images" => [{ "uri" => "image.png" }], "textures" => [{ "source" => 0 }], "materials" => [material]))
        expect { Riggle.load(path) }.to raise_error(ArgumentError, message)
      end
    end
  end

  it "tells unlit, double-sided, and masked glTF materials apart" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "materials.gltf")
      sign = { "doubleSided" => true, "alphaMode" => "MASK", "alphaCutoff" => 0.3, "extensions" => { "KHR_materials_unlit" => {} } }
      File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "extensionsRequired" => ["KHR_materials_unlit"], "materials" => [sign, {}]))
      materials = Riggle.load(path).materials

      expect(materials.map(&:unlit)).to eq([true, false])
      expect(materials.map(&:double_sided)).to eq([true, false])
      expect(materials.map(&:alpha_cutoff)).to eq([0.3, 0.5])
    end
  end

  it "reads glass and specular-glossiness glTF materials" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "materials.gltf")
      glass = { "extensions" => { "KHR_materials_transmission" => { "transmissionFactor" => 0.9 }, "KHR_materials_ior" => { "ior" => 1.33 } } }
      glossy = { "diffuseFactor" => [0.2, 0.4, 0.6, 1], "diffuseTexture" => { "index" => 0, "texCoord" => 1 }, "glossinessFactor" => 0.75 }
      old = { "extensions" => { "KHR_materials_pbrSpecularGlossiness" => glossy } }
      both = old.merge("pbrMetallicRoughness" => { "baseColorFactor" => [1, 0, 0, 1] })
      bytes = [0, 0, 0, 1, 0, 0, 0, 1, 0, *[0.0] * 6, *[0.5] * 6].pack("e*")
      File.binwrite(File.join(directory, "image.png"), "")
      File.write(path, JSON.generate(
        "asset" => { "version" => "2.0" },
        "extensionsRequired" => %w[KHR_materials_transmission KHR_materials_ior KHR_materials_pbrSpecularGlossiness],
        "images" => [{ "uri" => "image.png" }], "textures" => [{ "source" => 0 }], "materials" => [glass, {}, old, both],
        "buffers" => [{ "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => bytes.bytesize }],
        "bufferViews" => [[0, 36], [36, 24], [60, 24]].map { |offset, length| { "buffer" => 0, "byteOffset" => offset, "byteLength" => length } },
        "accessors" => %w[VEC3 VEC2 VEC2].each_with_index.map { |type, index| { "bufferView" => index, "componentType" => 5126, "count" => 3, "type" => type } },
        "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0, "TEXCOORD_0" => 1, "TEXCOORD_1" => 2 }, "material" => 2 }] }]
      ))
      scene = Riggle.load(path, load_images: false)
      materials = scene.materials

      expect(materials.map { |material| [material.transmission, material.ior] }).to eq([[0.9, 1.33], [0, 1.5], [0, 1.5], [0, 1.5]])
      expect(materials[2].base_color_factor).to eq([0.2, 0.4, 0.6, 1])
      expect([materials[2].metallic, materials[2].roughness, File.basename(materials[2].base_color_texture.path)]).to eq([0, 0.25, "image.png"])
      expect([materials[3].base_color_factor, materials[3].base_color_texture]).to eq([[1, 0, 0, 1], nil])
      expect(scene.meshes.first.primitives.first.uvs.map(&:to_a)).to eq([[0.5, 0.5]] * 3)
    end
  end

  it "names the compression of glTF geometry that has no plain copy" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "model.gltf")
      bytes = [0, 0, 0, 1, 0, 0, 0, 1, 0].pack("e*")
      stored = { "uri" => "data:application/octet-stream;base64,#{[bytes].pack("m0")}", "byteLength" => 36 }
      load = lambda do |buffer, accessor|
        File.write(path, JSON.generate(
          "asset" => { "version" => "2.0" }, "buffers" => [buffer], "bufferViews" => [{ "buffer" => 0, "byteLength" => 36 }],
          "accessors" => [{ "componentType" => 5126, "count" => 3, "type" => "VEC3" }.merge(accessor)],
          "meshes" => [{ "primitives" => [{ "attributes" => { "POSITION" => 0 }, "extensions" => { "KHR_draco_mesh_compression" => { "bufferView" => 0 } } }] }]
        ))
        Riggle.load(path).meshes.first.primitives.first.positions.map(&:to_a)
      end

      expect { load.call(stored, {}) }.to raise_error(Riggle::UnsupportedError, /KHR_draco_mesh_compression/)
      expect(load.call(stored, "bufferView" => 0)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0]])
      fallback = { "byteLength" => 36, "extensions" => { "EXT_unknown_compression" => { "fallback" => true } } }
      expect { load.call(fallback, "bufferView" => 0) }.to raise_error(Riggle::UnsupportedError, /EXT_unknown_compression/)
      expect(load.call(fallback.merge(stored), "bufferView" => 0)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0]])
    end
  end

  describe "meshopt compression" do
    # Written by the encoder of meshoptimizer 1.3.0, with the bytes that its decoder returns.
    let(:samples) { JSON.parse(File.read(File.join(__dir__, "fixtures/meshopt.json")), symbolize_names: true) }

    it "decodes every mode and filter" do
      samples.each do |sample|
        decoded = Riggle::Meshopt.decode(sample[:data].unpack1("m0"), **sample.slice(:mode, :filter, :count, :stride))
        next expect(decoded).to eq(sample[:decoded].unpack1("m0")) if %w[NONE EXPONENTIAL].include?(sample[:filter])

        # Filters may round differently.
        values = [decoded, sample[:decoded].unpack1("m0")].map { |bytes| bytes.unpack(sample[:stride] == 4 ? "C*" : "S<*") }
        expect(values.first.length).to eq(values.last.length)
        values.transpose.each { |value, wanted| expect(value).to be_within(1).of(wanted) }
      end
    end

    it "loads a glTF file without uncompressed data" do
      sample = samples.find { |entry| entry[:mode] == "TRIANGLES" }
      packed = sample[:data].unpack1("m0")
      positions = Array.new(24) { |index| [index, index % 5, 0] }
      stored = packed + ("\0" * (-packed.bytesize % 4)) + positions.flatten.pack("e*")
      load = lambda do |name, **changes|
        view = { buffer: 0, byteLength: packed.bytesize, count: sample[:count], byteStride: 2, mode: "TRIANGLES" }.merge(changes)
        json = {
          asset: { version: "2.0" }, extensionsUsed: [name], extensionsRequired: [name],
          buffers: [{ uri: "data:application/octet-stream;base64,#{[stored].pack("m0")}", byteLength: stored.bytesize }, { byteLength: sample[:count] * 2 }],
          bufferViews: [{ buffer: 0, byteOffset: stored.bytesize - 288, byteLength: 288 }, { buffer: 1, byteLength: sample[:count] * 2, extensions: { name => view } }],
          accessors: [{ bufferView: 0, componentType: 5126, count: 24, type: "VEC3" }, { bufferView: 1, componentType: 5123, count: sample[:count], type: "SCALAR" }],
          meshes: [{ primitives: [{ attributes: { POSITION: 0 }, indices: 1 }] }], nodes: [{ mesh: 0 }], scenes: [{ nodes: [0] }], scene: 0
        }
        Dir.mktmpdir do |directory|
          path = File.join(directory, "packed.gltf")
          File.write(path, JSON.generate(json))
          Riggle.load(path).meshes.first.primitives.first
        end
      end

      %w[EXT_meshopt_compression KHR_meshopt_compression].each do |name|
        primitive = load.call(name)
        expect(primitive.indices).to eq(sample[:decoded].unpack1("m0").unpack("S<*"))
        expect(primitive.positions.map(&:to_a)).to eq(positions)
      end
      expect { load.call("EXT_meshopt_compression", byteLength: 20) }.to raise_error(ArgumentError, /meshopt/)
      expect { load.call("EXT_meshopt_compression", mode: "OTHER") }.to raise_error(ArgumentError, /meshopt mode/)
      expect { load.call("EXT_meshopt_compression", count: 3) }.to raise_error(ArgumentError)
      # Four bytes for each index make more than the size of the view.
      expect { load.call("EXT_meshopt_compression", byteStride: 4) }.to raise_error(ArgumentError, "invalid glTF buffer view")
      expect { load.call("EXT_other") }.to raise_error(Riggle::UnsupportedError, /EXT_other/)
    end
  end

  it "reads the vertex colors of OBJ files" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "scan.obj")
      File.write(path, "v 0 0 0 1 0 0\nv 1 0 0 0 1 0\nv 0 1 0 0 0 0.5\nv 5 5 5 1\nusemtl a\nf 3 1 2\nusemtl b\nf 4 4 4\n")
      colored, plain = Riggle.load(path).meshes.first.primitives

      expect(colored.colors.map(&:to_a)).to eq([[0, 0, 0.5, 1], [1, 0, 0, 1], [0, 1, 0, 1]])
      expect(plain.colors).to be_nil
      flat = Riggle.load(path, normals: :flat).meshes.first.primitives.first
      expect(flat.colors.map(&:to_a)).to eq(colored.colors.map(&:to_a))
    end
  end

  it "writes a posed scene as an STL file" do
    points = [[0, 0, 0], [2, 0, 0], [0, 2, 0], [0, 0, 2]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    solid = Riggle::Primitive.new(positions: points, indices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3])
    lines = Riggle::Primitive.new(positions: points, indices: [0, 1], mode: :lines)
    node = Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [solid, lines]), children: [], translation: Riggle::Vec3.new(x: 1, y: 0, z: 0))
    scene = Riggle::Scene.new(meshes: [node.mesh], nodes: [node], scenes: [Riggle::SubScene.new(nodes: [0])])
    scene.apply_pose!(0 => { translation: [5, 0, 0] })

    Dir.mktmpdir do |directory|
      path = File.join(directory, "part.stl")
      expect(scene.write_stl(path)).to eq(path)
      written = Riggle.load(path)
      expect(written.meshes.first.primitives.first.indices.length).to eq(12)
      expect([written.bounds.min.to_a, written.bounds.max.to_a]).to eq([[5, 0, 0], [7, 2, 2]])
      expect(File.binread(path).unpack("e3", offset: 84)).to eq([0, 0, -1])
      node.mesh.primitives = [lines]
      expect { scene.write_stl(path) }.to raise_error(ArgumentError, /no triangles/)
    end
  end

  it "writes a posed scene with its colors as a PLY file" do
    points = [[9, 9, 9], [0, 0, 0], [2, 0, 0], [0, 2, 0]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    up = Array.new(4) { Riggle::Vec3.new(x: 0, y: 0, z: 1) }
    uvs = [[0, 0], [0, 0.25], [1, 0], [0, 1]].map { |x, y| Riggle::Vec2.new(x: x, y: y) }
    red = Riggle::Material.new(base_color_factor: [1, 0, 0, 0.4])
    colors = [[0, 0, 0, 1], [1, 1, 1, 1], [0.2, 1, 1, 1], [0, 1, 1, 0.5]].map { |r, g, b, a| Riggle::Color.new(r: r, g: g, b: b, a: a) }
    painted = Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, colors: colors, indices: [1, 2, 3], material: red)
    plain = Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, indices: [3, 2, 1])
    dots = Riggle::Primitive.new(positions: points.first(2), mode: :points)
    lines = Riggle::Primitive.new(positions: points, indices: [0, 1], mode: :lines)
    node = Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [painted, plain, lines]), children: [], translation: Riggle::Vec3.new(x: 5, y: 0, z: 0))
    scene = Riggle::Scene.new(meshes: [node.mesh], nodes: [node], scenes: [Riggle::SubScene.new(nodes: [0])])

    Dir.mktmpdir do |directory|
      path = File.join(directory, "part.ply")
      read = -> { Riggle.load(path).meshes.first.primitives.first }
      expect(scene.write_ply(path)).to eq(path)
      written = read.call
      expect(written.positions.map(&:to_a)).to eq([[5, 0, 0], [7, 0, 0], [5, 2, 0]] * 2)
      expect(written.indices).to eq([0, 1, 2, 5, 4, 3])
      expect(written.normals.map(&:to_a).uniq).to eq([[0, 0, 1]])
      expect(written.uvs.map(&:to_a)).to eq([[0, 0.25], [1, 0], [0, 1]] * 2)
      expect(written.colors.map { |color| color.to_a.map { |value| (value * 255).round } }).to eq([[255, 0, 0, 102], [51, 0, 0, 102], [0, 0, 0, 51], *[[255] * 4] * 3])

      node.mesh.primitives = [plain, dots]
      scene.write_ply(path)
      expect(read.call.to_h.values_at(:normals, :uvs, :colors)).to eq([nil, nil, nil])
      expect(read.call.positions.length).to eq(5)

      node.mesh.primitives = [dots]
      scene.write_ply(path)
      expect([read.call.mode, read.call.positions.map(&:to_a)]).to eq([:points, [[14, 9, 9], [5, 0, 0]]])

      node.mesh.primitives = [lines]
      expect { scene.write_ply(path) }.to raise_error(ArgumentError, /no triangles or points/)
    end
  end

  it "writes a posed scene with its materials and textures as a GLB file" do
    points = [[9, 9, 9], [0, 0, 0], [2, 0, 0], [0, 2, 0]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    up = Array.new(4) { Riggle::Vec3.new(x: 0, y: 0, z: 1) }
    uvs = [[0, 0], [0, 0.25], [1, 0], [0, 1]].map { |x, y| Riggle::Vec2.new(x: x, y: y) }
    colors = Array.new(4) { |index| Riggle::Color.new(r: 1, g: index / 4.0, b: 0, a: 1) }
    image = Riggle::TextureRef.new(image: Tessel::Image.new(2, 1, fill: "#ff8000"))
    glass = Riggle::Material.new(name: "Glass", base_color_factor: [1, 0, 0, 0.5], base_color_texture: image, emissive: [0, 2, 4], emissive_texture: image,
                                 normal_texture: image, normal_scale: 0.5, metallic: 0.25, roughness: 0.5, alpha_mode: "MASK", alpha_cutoff: 0.25, double_sided: true, unlit: true, transmission: 0.5, ior: 1.25)
    faint = Riggle::Material.new(name: "Faint", base_color_factor: [1, 1, 1, 0.5])
    painted = Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, colors: colors, indices: [1, 2, 3], material: glass)
    dots = Riggle::Primitive.new(positions: points.first(2), mode: :points)
    lines = Riggle::Primitive.new(positions: points, indices: [1, 2], mode: :lines, material: faint)
    node = Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: [painted, dots, lines]), children: [], translation: Riggle::Vec3.new(x: 5, y: 0, z: 0))
    scene = Riggle::Scene.new(meshes: [node.mesh], nodes: [node], scenes: [Riggle::SubScene.new(nodes: [0])])

    Dir.mktmpdir do |directory|
      path = File.join(directory, "part.glb")
      expect(scene.write_glb(path)).to eq(path)
      first, second, third = Riggle.load(path).world_primitives
      expect(first.positions.map(&:to_a)).to eq([[5, 0, 0], [7, 0, 0], [5, 2, 0]])
      expect(first.normals.map(&:to_a).uniq).to eq([[0, 0, 1]])
      expect(first.uvs.map(&:to_a)).to eq([[0, 0.25], [1, 0], [0, 1]])
      expect(first.colors.map(&:to_a)).to eq([[1, 0.25, 0, 1], [1, 0.5, 0, 1], [1, 0.75, 0, 1]])
      textures = %i[base_color_texture emissive_texture normal_texture]
      expect(first.material.to_h.except(*textures)).to eq(glass.to_h.except(*textures))
      expect(textures.map { |name| first.material[name].image.to_rgba_bytes }).to eq([image.image.to_rgba_bytes] * 3)
      expect([second.mode, second.positions.map(&:to_a)]).to eq([:points, [[14, 9, 9], [5, 0, 0]]])
      expect(third.to_h.values_at(:mode, :indices)).to eq([:lines, [0, 1]])
      expect(third.material.to_h.values_at(:alpha_mode, :metallic, :roughness)).to eq(["BLEND", 0, 1])

      node.mesh.primitives = []
      expect { scene.write_glb(path) }.to raise_error(ArgumentError, /nothing to write/)
    end
  end

  it "writes any model as an OBJ file with its materials and textures" do
    points = [[9, 9, 9], [0, 0, 0], [2, 0, 0], [0, 2, 0.125]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    up = [Riggle::Vec3.new(x: 0, y: 0, z: 1)] * 4
    uvs = [[0, 0], [0, 0.25], [1, 0], [0, 1]].map { |x, y| Riggle::Vec2.new(x: x, y: y) }
    colors = Array.new(4) { |index| Riggle::Color.new(r: 1, g: index / 4.0, b: 0, a: 1) }
    images = ["#ff8000", "#0080ff"].map { |color| Riggle::TextureRef.new(image: Tessel::Image.new(2, 1, fill: color)) }
    paint = Riggle::Material.new(name: "Red  paint", base_color_factor: [1, 0, 0, 0.5], base_color_texture: images[0], emissive: [0, 2, 4], emissive_texture: images[1], normal_texture: images[1], metallic: 0.25, roughness: 0.5)
    other = Riggle::Material.new(name: "Red paint", base_color_factor: [0, 1, 0, 1])
    parts = [
      Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, colors: colors, indices: [1, 2, 3], material: paint),
      Riggle::Primitive.new(positions: points, normals: up, indices: [3, 2, 1], material: other),
      Riggle::Primitive.new(positions: points.first(2), normals: up.first(2), mode: :points),
      Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, indices: [1, 2, 2, 3], mode: :lines, material: other),
      Riggle::Primitive.new(positions: points, uvs: uvs, indices: [1, 2, 3]),
      Riggle::Primitive.new(positions: [], indices: [])
    ]
    node = Riggle::Node.new(mesh: Riggle::Mesh.new(primitives: parts), children: [], translation: Riggle::Vec3.new(x: 5, y: 0, z: 0))
    scene = Riggle::Scene.new(meshes: [node.mesh], nodes: [node], scenes: [Riggle::SubScene.new(nodes: [0])])

    Dir.mktmpdir do |directory|
      path = File.join(directory, "my part.obj")
      expect(scene.write_obj(path)).to eq(path)
      expect(Dir.children(directory)).to contain_exactly("my part.obj", "my part.mtl", "my part_1.png", "my part_2.png")
      first, second, dots, lines, last = Riggle.load(path).world_primitives
      expect(first.positions.map(&:to_a)).to eq([[5, 0, 0], [7, 0, 0], [5, 2, 0.125]])
      expect(first.normals.map(&:to_a).uniq).to eq([[0, 0, 1]])
      expect(first.uvs.map(&:to_a)).to eq([[0, 0.25], [1, 0], [0, 1]])
      expect(first.colors.map(&:to_a)).to eq([[1, 0.25, 0, 1], [1, 0.5, 0, 1], [1, 0.75, 0, 1]])
      expect(first.material.to_h.slice(:name, :base_color_factor, :emissive, :metallic, :roughness))
        .to eq(name: "Red paint", base_color_factor: [1, 0, 0, 0.5], emissive: [0, 2, 4], metallic: 0.25, roughness: 0.5)
      expect(%i[base_color_texture emissive_texture normal_texture].map { |name| Tessel.read(first.material[name].path)[0, 0] }).to eq([[255, 128, 0, 255], [0, 128, 255, 255], [0, 128, 255, 255]])
      expect([second.material.name, second.material.base_color_factor, second.uvs, second.positions.first.to_a]).to eq(["Red paint_2", [0, 1, 0, 1], nil, [5, 2, 0.125]])
      expect([dots.mode, dots.positions.map(&:to_a)]).to eq([:points, [[14, 9, 9], [5, 0, 0]]])
      expect([lines.mode, lines.indices, lines.uvs.map(&:to_a)]).to eq([:lines, [0, 1, 1, 2], [[0, 0.25], [1, 0], [0, 1]]])
      expect([last.normals, last.material.name, last.uvs.length]).to eq([nil, "default", 3])

      again = File.join(directory, "again.obj")
      Riggle.load(path).write_obj(again)
      expect(File.read(again).lines.drop(2)).to eq(File.read(path).lines.drop(2))
      expect(File.binread(File.join(directory, "again_2.png"))).to eq(File.binread(File.join(directory, "my part_2.png")))

      node.mesh.primitives = []
      expect { scene.write_obj(path) }.to raise_error(ArgumentError, /nothing to write/)
    end
  end

  it "copies the texture files of an OBJ model into a GLB file" do
    Dir.mktmpdir do |directory|
      write = ->(name, text) { File.join(directory, name).tap { |path| File.binwrite(path, text) } }
      path = write.call("sign.obj", "mtllib sign.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nusemtl a\nf 1/1 2/1 3/1\nusemtl b\nf 1/1 2/1 3/1\nusemtl c\nf 1/1 2/1 3/1\n")
      write.call("sign.mtl", "newmtl a\nmap_Kd a.png\nnewmtl b\nmap_Kd b.ppm\nnewmtl c\nmap_Kd lost.png\n")
      png = File.binread(write.call("a.png", Tessel::PNG.encode(Tessel::Image.new(2, 2, fill: "#336699"), metadata: { "Title" => "kept" })))
      Tessel::Image.new(1, 1, fill: "#ff0000").write(File.join(directory, "b.ppm"))

      target = File.join(directory, "sign.glb")
      expect { Riggle.load(path).write_glb(target) }.to output(/left out a texture.*lost\.png/).to_stderr
      expect(File.binread(target)).to include(png)
      images = Riggle.load(target).materials.map { |material| material.base_color_texture&.image }
      expect(images.map { |image| image && [image.width, *image[0, 0]] }).to eq([[2, 51, 102, 153, 255], [1, 255, 0, 0, 255], nil])
    end
  end

  describe "STL files" do
    corners = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 0], [0, 1, 0], [0, 0, 1]]
    text = lambda do |points|
      facets = points.each_slice(3).map do |facet|
        ["facet normal 0 0 0", " outer loop", *facet.map { |point| "  vertex #{point.join(" ")}" }, " endloop", "endfacet"]
      end
      ["solid part", *facets, "endsolid part", ""].join("\n")
    end
    binary = lambda do |points, header: "made by hand"|
      [header, points.length / 3].pack("a80L<") + points.each_slice(3).map { |facet| [0, 0, 0, *facet.flatten, 0].pack("e12S<") }.join
    end

    def load_stl(data, **options)
      Dir.mktmpdir do |directory|
        path = File.join(directory, "part.STL")
        File.binwrite(path, data)
        Riggle.load(path, **options)
      end
    end

    { "text" => text.call(corners), "text with CRLF" => text.call(corners).gsub("\n", "\r\n").upcase, "binary" => binary.call(corners),
      "binary that starts with solid" => binary.call(corners, header: "solid part") }.each do |name, data|
      it "loads #{name} and shares equal corners" do
        primitive = load_stl(data).meshes.first.primitives.first

        expect(primitive.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]])
        expect(primitive.indices).to eq([0, 1, 2, 0, 2, 3])
        expect(primitive.mode).to eq(:triangles)
      end
    end

    it "shares corners at negative zero, which has other bytes" do
      primitive = load_stl(binary.call([[0.0, 0, 0], [1, 0, 0], [0, 1, 0], [-0.0, 0, 0], [0, 1, 0], [0, 0, 1]])).meshes.first.primitives.first

      expect(primitive.indices).to eq([0, 1, 2, 0, 2, 3])
    end

    it "generates normals" do
      flat, smooth = %i[flat smooth].map { |normals| load_stl(binary.call(corners), normals: normals).meshes.first.primitives.first }

      expect(flat.normals.map(&:to_a)).to eq([[0, 0, 1]] * 3 + [[1, 0, 0]] * 3)
      expect(smooth.normals.first.to_a).to match([be_within(1e-6).of(Math.sqrt(0.5)), 0, be_within(1e-6).of(Math.sqrt(0.5))])
    end

    it "accepts a file without triangles" do
      expect([text.call([]), binary.call([])].map { |data| load_stl(data).bounds }).to eq([nil, nil])
    end

    it "rejects malformed files" do
      { binary.call(corners)[0..-2] => /truncated/, text.call(corners).lines.first(12).join => /three vertices/,
        text.call(corners).sub("vertex 1 0 0", "vertex 1 0") => /invalid STL vertex/, text.call(corners).sub("vertex 1", "vertex one") => /one/,
        binary.call([[Float::NAN, 0, 0], *corners.drop(1)]) => /finite/, "glTF" => /not an STL file/ }.each do |data, message|
        expect { load_stl(data) }.to raise_error(ArgumentError, message)
      end
    end
  end

  describe "PLY files" do
    header = <<~PLY
      ply
      format %s 1.0
      comment made by hand
      element vertex 4
      property float x
      property double y
      property float z
      property uchar red
      property uchar green
      property uchar blue
      property uchar alpha
      property float nx
      property float ny
      property float nz
      property float s
      property float t
      element edge 1
      property int start
      property list uchar short others
      element face 2
      property uchar flag
      property list uchar int vertex_indices
      end_header
    PLY
    vertices = [[0, 0, 0, 255, 0, 0, 51, 0, 0, 1, 0, 0], [1, 0, 0, 0, 255, 0, 255, 0, 0, 1, 1, 0],
                [1, 1, 0, 0, 0, 255, 255, 0, 0, 1, 1, 1], [0, 1, 0, 0, 0, 0, 255, 0, 0, 1, 0, 1]]
    faces = [[7, 4, 0, 1, 2, 3], [8, 3, 0, 1, 2]]
    binary = lambda do |order, float, double|
      vertices.map { |vertex| vertex.pack("#{float}#{double}#{float}C4#{float}5") }.join + [5, 2, 1, 2].pack("l#{order}Cs#{order}2") +
        faces.map { |face| face.pack("CCl#{order}*") }.join
    end
    text = format(header, "ascii") + [*vertices, [5, 2, 1, 2], *faces].map { |row| "#{row.join(" ")}\n" }.join

    def load_ply(data, **options)
      Dir.mktmpdir do |directory|
        path = File.join(directory, "scan.ply")
        File.binwrite(path, data)
        Riggle.load(path, **options)
      end
    end

    { "text" => text, "text with CRLF" => text.gsub("\n", "\r\n"),
      "little endian" => format(header, "binary_little_endian") + binary.call("<", "e", "E"),
      "mixed line ending" => format(header, "binary_little_endian").sub(/\n\z/, "\r\n") + binary.call("<", "e", "E"),
      "big endian" => format(header, "binary_big_endian") + binary.call(">", "g", "G") }.each do |name, data|
      it "loads #{name} files" do
        primitive = load_ply(data).meshes.first.primitives.first

        expect(primitive.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]])
        expect(primitive.normals.map(&:to_a)).to eq([[0, 0, 1]] * 4)
        expect(primitive.uvs.map(&:to_a)).to eq([[0, 1], [1, 1], [1, 0], [0, 0]])
        expect(primitive.colors.first(2).map(&:to_a)).to eq([[1, 0, 0, 0.2], [0, 1, 0, 1]])
        expect(primitive.indices).to eq([0, 1, 2, 0, 2, 3, 0, 1, 2])
      end
    end

    it "loads files without faces as points" do
      cloud = "ply\nformat ascii 1.0\nelement vertex 2\nproperty float z\nproperty float y\nproperty float x\n%send_header\n3 2 1\n6 5 4\n"
      ["", "element face 0\nproperty list uchar int vertex_indices\n"].each do |faceless|
        primitive = load_ply(format(cloud, faceless), normals: :smooth).meshes.first.primitives.first

        expect(primitive.mode).to eq(:points)
        expect(primitive.positions.map(&:to_a)).to eq([[1, 2, 3], [4, 5, 6]])
        expect([primitive.indices, primitive.normals, primitive.uvs, primitive.colors]).to eq([[0, 1], nil, nil, nil])
      end
    end

    it "keeps, replaces, or adds normals" do
      bare = "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_index\nend_header\n0 0 0\n0 1 0\n1 0 0\n3 0 1 2\n"
      normals = ->(data, mode) { load_ply(data, normals: mode).meshes.first.primitives.first.normals&.first&.to_a }

      expect(%i[keep smooth flat].map { |mode| normals.call(bare, mode) }).to eq([nil, [0, 0, -1], [0, 0, -1]])
      tilted = text.sub("0 0 0 255 0 0 51 0 0 1", "0 0 0 255 0 0 51 1 0 0")
      expect(%i[keep smooth force_smooth].map { |mode| normals.call(tilted, mode) }).to eq([[1, 0, 0], [1, 0, 0], [0, 0, 1]])
    end

    it "rejects malformed files" do
      little = format(header, "binary_little_endian") + binary.call("<", "e", "E")
      {
        little[0..-2] => [ArgumentError, /truncated/],
        text.lines[0..-2].join => [ArgumentError, /truncated/],
        text.sub("3 0 1 2\n", "3 0 1\n") => [ArgumentError, /invalid PLY line/],
        text.sub("3 0 1 2\n", "3 0 1 4\n") => [ArgumentError, /out of range/],
        text.sub("3 0 1 2\n", "3 0 1 -1\n") => [ArgumentError, /out of range/],
        text.sub("3 0 1 2\n", "2 0 1\n") => [ArgumentError, /at least three/],
        text.sub("property float x\n", "") => [ArgumentError, /need x, y, and z/],
        text.sub("property float x\n", "property half x\n") => [ArgumentError, /invalid PLY property/],
        text.sub("element vertex 4", "element vertex -4") => [ArgumentError, /invalid PLY element/],
        text.sub("ascii", "utf8") => [Riggle::UnsupportedError, /utf8/],
        text.sub("element face 2", "element tristrips 2") => [Riggle::UnsupportedError, /triangle strips/],
        "solid" => [ArgumentError, /not a PLY file/]
      }.each { |data, (type, message)| expect { load_ply(data) }.to raise_error(type, message) }
    end
  end

  it "transposes glTF column-major node matrices before transforming points" do
    path = File.join(Dir.tmpdir, "riggle-matrix.gltf")
    File.write(path, JSON.generate("asset" => { "version" => "2.0" }, "nodes" => [{ "matrix" => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 3, 4, 5, 1] }]))
    origin = Riggle::Vec3.new(x: 0, y: 0, z: 0)
    expect(Riggle.load(path).world_matrix(0).transform(origin).to_a).to eq([3.0, 4.0, 5.0])
  end

  it "applies dual quaternion skinning to rigid translations" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 2, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 1, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])
    primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 1, y: 0, z: 0)], joints: [[0]], weights: [[1.0]])
    skin = Riggle::Skin.new(joints: [0], inverse_bind_matrices: [Riggle::Mat4.identity])

    expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to eq([3.0, 0.0, 0.0])
  end

  it "keeps a shared translation when blending rotated joints" do
    origin = Riggle::Vec3.new(x: 0.0, y: 0.0, z: 0.0)
    translation = Riggle::Vec3.new(x: 2.0, y: 0.0, z: 0.0)
    scale = Riggle::Vec3.new(x: 1.0, y: 1.0, z: 1.0)
    nodes = [0.0, Math.sqrt(0.5)].map do |sine|
      Riggle::Node.new(children: [], translation: translation, rotation: Riggle::Quat.new(x: 0.0, y: 0.0, z: sine, w: Math.sqrt(1 - sine * sine)), scale: scale)
    end
    scene = Riggle::Scene.new(nodes: nodes)
    primitive = Riggle::Primitive.new(positions: [origin], joints: [[0, 1]], weights: [[0.5, 0.5]])
    skin = Riggle::Skin.new(joints: [0, 1], inverse_bind_matrices: [Riggle::Mat4.identity, Riggle::Mat4.identity])

    result = Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first
    expect(result.x).to be_within(1e-10).of(2.0)
    expect(result.y).to be_within(1e-10).of(0.0)
  end

  it "rejects invalid vertex joint indices for positions and normals" do
    origin = Riggle::Vec3.new(x: 0.0, y: 0.0, z: 0.0)
    node = Riggle::Node.new(children: [], translation: origin, rotation: Riggle::Quat.new(x: 0.0, y: 0.0, z: 0.0, w: 1.0), scale: Riggle::Vec3.new(x: 1.0, y: 1.0, z: 1.0))
    scene = Riggle::Scene.new(nodes: [node])
    skin = Riggle::Skin.new(joints: [0])

    [-1, 1].each do |index|
      primitive = Riggle::Primitive.new(positions: [origin], normals: [origin], joints: [[index]], weights: [[1.0]])
      %i[lbs dqs].each do |method|
        expect { Riggle::Skinning.apply(primitive, skin, scene, method: method) }.to raise_error(ArgumentError, /joint index/)
        expect { Riggle::Skinning.apply_normals(primitive, skin, scene, method: method) }.to raise_error(ArgumentError, /joint index/)
      end
    end
  end

  it "falls back to linear blend skinning for non rigid transforms" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 2, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])
    primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 1, y: 0, z: 0)], joints: [[0]], weights: [[1.0]])
    skin = Riggle::Skin.new(joints: [0], inverse_bind_matrices: [Riggle::Mat4.identity])

    expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to eq([2.0, 0.0, 0.0])
  end

  it "falls back to linear blend skinning for mirrored transforms" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: -1, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])
    primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 1, y: 2, z: 3)], normals: [Riggle::Vec3.new(x: 1, y: 0, z: 0)], joints: [[0]], weights: [[1.0]])
    skin = Riggle::Skin.new(joints: [0])

    expect(Riggle::Skinning.apply(primitive, skin, scene, method: :dqs).first.to_a).to eq([-1.0, 2.0, 3.0])
    expect(Riggle::Skinning.apply_normals(primitive, skin, scene, method: :dqs).first.to_a).to eq([-1.0, 0.0, 0.0])
  end

  it "skins normals with inverse transpose and DQS rotation" do
    node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: 0, w: 1), scale: Riggle::Vec3.new(x: 2, y: 1, z: 1))
    scene = Riggle::Scene.new(nodes: [node])
    normal = Riggle::Vec3.new(x: 1, y: 1, z: 0).normalize
    primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 0, y: 0, z: 0)], normals: [normal], joints: [[0]], weights: [[1.0]])
    skin = Riggle::Skin.new(joints: [0], inverse_bind_matrices: [Riggle::Mat4.identity])

    transformed = Riggle::Skinning.apply_normals(primitive, skin, scene).first
    expect(transformed.x).to be_within(1e-6).of(1.0 / Math.sqrt(5))
    expect(transformed.y).to be_within(1e-6).of(2.0 / Math.sqrt(5))

    rotated_node = Riggle::Node.new(children: [], translation: Riggle::Vec3.new(x: 0, y: 0, z: 0), rotation: Riggle::Quat.new(x: 0, y: 0, z: Math.sqrt(0.5), w: Math.sqrt(0.5)), scale: Riggle::Vec3.new(x: 1, y: 1, z: 1))
    rotated_scene = Riggle::Scene.new(nodes: [rotated_node])
    rotated_primitive = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 0, y: 0, z: 0)], normals: [Riggle::Vec3.new(x: 1, y: 0, z: 0)], joints: [[0]], weights: [[1.0]])
    rotated = Riggle::Skinning.apply_normals(rotated_primitive, skin, rotated_scene, method: :dqs).first
    expect(rotated.x).to be_within(1e-6).of(0.0)
    expect(rotated.y).to be_within(1e-6).of(1.0)
    expect(rotated.z).to be_within(1e-6).of(0.0)
  end

  it "counts open edges and measures the volume of a solid" do
    corners = [0, 1].product([0, 2], [0, 3])
    faces = [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
    box = Riggle.mesh(corners, faces, normals: :flat)
    expect([box.open_edges, box.volume.abs]).to eq([0, 6.0])
    expect(Riggle.mesh(corners, faces.drop(1)).open_edges).to eq(4)
    expect(Riggle.mesh(corners, [faces[0].reverse, *faces.drop(1)]).open_edges).to eq(8)

    # The rows of points at the poles, and the first and the last column, meet only almost.
    points = (0..12).to_a.product((0..12).to_a).map do |row, column|
      tilt, turn = Math::PI * row / 12, Math::PI * column / 6
      [Math.sin(tilt) * Math.cos(turn), Math.cos(tilt), Math.sin(tilt) * Math.sin(turn)]
    end
    ball = Riggle.mesh(points, 12.times.to_a.product(12.times.to_a).map { |row, column| corner = row * 13 + column; [corner, corner + 1, corner + 14, corner + 13] })
    expect(ball.open_edges).to eq(0)
    expect(ball.volume.abs).to be_between(3.5, 4.19)
    expect([Riggle::Scene.new.open_edges, Riggle::Scene.new.volume]).to eq([0, 0.0])
  end

  it "leaves out the triangles that a shape needs least" do
    size = 8
    count = ->(scene) { scene.world_primitives.sum { |primitive| primitive.indices.length / 3 } }
    walls = [[[0, 0, 1], [1, 0, 0], [0, 1, 0]], [[1, 0, 0], [-1, 0, 0], [0, 1, 0]], [[1, 0, 1], [0, 0, -1], [0, 1, 0]],
             [[0, 0, 0], [0, 0, 1], [0, 1, 0]], [[0, 1, 1], [1, 0, 0], [0, 0, -1]], [[0, 0, 0], [1, 0, 0], [0, 0, 1]]]
    steps = (0..size).to_a.product((0..size).to_a).map { |pair| pair.map { |step| step.fdiv(size) } }
    points = walls.flat_map { |corner, right, up| steps.map { |u, v| corner.zip(right, up).map { |start, x, y| start + x * u + y * v } } }
    faces = walls.each_index.flat_map do |wall|
      (0...size).to_a.product((0...size).to_a).map { |row, column| first = wall * (size + 1)**2 + row * (size + 1) + column; [first, first + size + 1, first + size + 2, first + 1] }
    end
    [{}, { normals: :flat }, { uvs: steps * 6 }].each do |options|
      box = Riggle.mesh(points, faces, material: Riggle::Material.new(name: "wood"), **options)
      small = box.simplify(12)
      expect([count.call(box), count.call(small), small.open_edges, small.volume.round(9)]).to eq([768, 12, 0, 1.0])
      primitive = small.world_primitives.first
      expect(primitive.material.name).to eq("wood")
      primitive.positions.zip(primitive.uvs).each { |position, uv| expect(points.zip(steps * 6)).to include([position.to_a, uv.to_a]) } if options[:uvs]
      expect(primitive.normals.map { |normal| normal.to_a.map(&:abs).sort }.uniq).to eq([[0, 0, 1]]) if options[:normals]
      expect(primitive.positions.length).to eq(24) if options[:normals]
    end

    # An open sheet keeps its outline, and the line between two materials.
    sheet = steps.map { |u, v| Riggle::Vec3.new(x: u, y: 0.0, z: -v) }
    halves = faces.first(size * size).flat_map { |a, b, c, d| [a, b, c, a, c, d] }.each_slice(3).partition { |corner,| corner < 27 }
    parts = halves.map { |half| Riggle::Primitive.new(positions: sheet, indices: half.flatten, material: Riggle::Material.new) }
    small = Riggle::Scene.new(meshes: [Riggle::Mesh.new(primitives: parts)]).simplify(4)
    expect(small.world_primitives.map { |part| [part.indices.length, part.bounds.min.x, part.bounds.max.x] }).to eq([[6, 0.0, 0.375], [6, 0.375, 1.0]])

    box = Riggle.mesh(points, faces)
    expect(count.call(box.simplify(1000))).to eq(768)
    expect { box.simplify(0) }.to raise_error(ArgumentError, "the number of triangles must be a positive integer, got 0")
  end

  it "leaves out triangles in any direction of space" do
    size = 4
    axes = [[2, 3, 6], [3, -6, 2], [6, 2, -3]].map { |axis| axis.map { |value| value / 7.0 } }
    place = ->(*point) { axes.map { |axis| axis.zip(point).sum { |one, other| one * other }.round(9) } }
    steps = (0..size).to_a.product((0..size).to_a).map { |pair| pair.map { |step| step.fdiv(size) } }
    squares = (0...size).to_a.product((0...size).to_a).map { |row, column| first = row * (size + 1) + column; [first, first + size + 1, first + size + 2, first + 1] }

    left = ->(points, faces, count) { Riggle.mesh(points, faces).simplify(count).world_primitives.first.positions.map { |position| points.index(position.to_a) } }

    # A roof needs its corners and the ends of its ridge.
    roof = steps.map { |u, v| place.call(u, [v, 1 - v].min * 1.5, v) }
    expect(left.call(roof, squares, 4)).to match_array([0, 2, 4, 20, 22, 24])

    # The halves of the sheet face opposite sides, so the line between them stays.
    sheet = steps.map { |u, v| place.call(u, 0, v) }
    expect(left.call(sheet, squares, 2)).to match_array([0, 4, 20, 24])
    expect(left.call(sheet, squares.first(8) + squares.last(8).map(&:reverse), 2)).to include(*10..14)
  end

  it "keeps the line between two parts of a texture, and the line where three sheets meet" do
    size = 6
    squares = lambda do |start|
      (0...size).to_a.product((0...size).to_a).map { |row, column| first = start + row * (size + 1) + column; [first, first + size + 1, first + size + 2, first + 1] }
    end
    steps = (0..size).to_a.product((0..size).to_a).map { |pair| pair.map { |step| step.fdiv(size) } }

    # The line has a corner in the middle, and each part has its own vertices on it.
    bend = ->(v) { 1 + [v, 1 - v].min }
    points = steps.map { |u, v| [u * bend.call(v), v, 0] } + steps.map { |u, v| [bend.call(v) + u * (3 - bend.call(v)), v, 0] }
    uvs = steps.map { |u, v| [u, v] } + steps.map { |u, v| [u + 5, v] }
    small = Riggle.mesh(points, squares.call(0) + squares.call(steps.length), uvs: uvs).simplify(6).world_primitives.first
    corners = [[0, 0], [0, 1], [1, 0], [1, 1], [1.5, 0.5], [1, 0], [1, 1], [1.5, 0.5], [3, 0], [3, 1]]
    expect(small.positions.map { |position| [position.x, position.y].map { |value| value.round(9) } }).to match_array(corners)
    small.positions.zip(small.uvs).each { |position, uv| expect(points.zip(uvs)).to include([position.to_a, uv.to_a]) }

    sheets = [[1, 0], [-1, 1], [-1, -1]].flat_map { |x, y| steps.map { |u, v| [x * u, y * u, v] } }
    small = Riggle.mesh(sheets, 3.times.flat_map { |sheet| squares.call(sheet * steps.length) }).simplify(1).world_primitives.first
    expect(small.positions.select { |position| position.x.zero? }.map(&:z).uniq.sort).to eq((0..size).map { |step| step.fdiv(size) })
  end

  it "keeps the normals of a smooth shape that it simplifies" do
    points = (0..8).to_a.product((0..15).to_a).map do |row, column|
      tilt, turn = Math::PI * row / 8, Math::PI * column / 8
      [Math.sin(tilt) * Math.cos(turn), Math.cos(tilt), Math.sin(tilt) * Math.sin(turn)]
    end
    faces = (0...8).to_a.product((0..15).to_a).map { |row, column| first, second = row * 16 + column, row * 16 + (column + 1) % 16; [first, second, second + 16, first + 16] }
    ball = Riggle.mesh(points, faces, normals: :smooth)
    corners = ->(scene) { scene.world_primitives.first.then { |primitive| primitive.positions.zip(primitive.normals) } }
    small = ball.simplify(80)
    expect(small.world_primitives.first.indices.length / 3).to be_between(70, 80)
    expect([small.open_edges, corners.call(small) - corners.call(ball)]).to eq([0, []])
    expect(small.volume.abs).to be_within(0.5).of(ball.volume.abs)
  end

  it "converts primitives to RBGL buffers and fills missing attributes" do
    require "riggle/rbgl"
    primitive = Riggle::Primitive.new(
      positions: [Riggle::Vec3.new(x: 0, y: 0, z: 0), Riggle::Vec3.new(x: 1, y: 0, z: 0), Riggle::Vec3.new(x: 0, y: 1, z: 0)],
      indices: [0, 1, 2]
    )

    buffers = nil
    expect { buffers = primitive.to_rbgl(layout: :position_normal_uv) }.to output(/missing attributes/).to_stderr
    vertex_buffer, index_buffer = buffers

    expect(vertex_buffer.get_vertex(0)[:normal].to_a).to eq([0.0, 0.0, 1.0])
    expect(vertex_buffer.get_vertex(0)[:uv].to_a).to eq([0.0, 0.0])
    expect(index_buffer.indices).to eq([0, 1, 2])
  end

  describe "the riggle command" do
    require "open3"
    require "rbconfig"

    def riggle(*arguments)
      Open3.capture3(RbConfig.ruby, "-I#{File.expand_path("../lib", __dir__)}", File.expand_path("../exe/riggle", __dir__), *arguments)
    end

    around { |example| Dir.mktmpdir { |directory| Dir.chdir(directory) { example.run } } }

    it "prints its version" do
      expect(riggle("-v").first).to eq("#{Riggle::VERSION}\n")
    end

    before do
      File.write("tent.obj", "v 0 0 0\nv 1 0 0\nv 0 2 0\nv 0 0 3\nf 1 2 3\nf 1 2 4\n")
      data = [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 4, 0, 8, 0, 0, 0, 0].pack("e*")
      File.write("move.gltf", JSON.generate(
        asset: { version: "2.0" }, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }], meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
        buffers: [{ byteLength: data.bytesize, uri: "data:application/octet-stream;base64,#{[data].pack("m0")}" }],
        bufferViews: [[0, 36], [36, 8], [44, 24]].map { |offset, length| { buffer: 0, byteOffset: offset, byteLength: length } },
        accessors: [{ bufferView: 0, componentType: 5126, count: 3, type: "VEC3" }, { bufferView: 1, componentType: 5126, count: 2, type: "SCALAR" },
                    { bufferView: 2, componentType: 5126, count: 2, type: "VEC3" }],
        animations: [{ name: "fall", samplers: [{ input: 1, output: 2 }], channels: [{ sampler: 0, target: { node: 0, path: "translation" } }] }]
      ))
    end

    it "shows what is in a model" do
      output, _, status = riggle("info", "tent.obj", "move.gltf")

      expect(status).to be_success
      expect(output).to include("tent.obj\n  shapes      2 triangles, 4 vertices\n  size        1 x 2 x 3\n  center      0.5, 1, 1.5\n")
      expect(output).to include("move.gltf\n", "  animation   fall, 4 seconds\n")
    end

    it "tells whether a model is a solid" do
      File.write("solid.obj", "v 0 0 0\nv 1 0 0\nv 0 2 0\nv 0 0 3\nf 1 3 2\nf 1 2 4\nf 1 4 3\nf 2 3 4\n")
      File.write("open.obj", File.read("solid.obj").sub("f 2 3 4\n", ""))

      expect(riggle("info", "solid.obj").first).to include("  volume      1\n")
      expect(riggle("info", "open.obj").first).to include("  surface     open, with 3 edges that no other triangle continues\n")
    end

    it "turns a model for 3D printers and back" do
      riggle("convert", "tent.obj", "up.stl", "--up", "z")
      riggle("convert", "up.stl", "back.stl", "--up", "y")
      before, up, back = %w[tent.obj up.stl back.stl].map { |path| Riggle.load(path) }
      sizes = [before, up, back].map { |scene| (scene.bounds.max - scene.bounds.min).to_a.map { |side| side.round(4) } }

      expect(sizes).to eq([sizes[0], sizes[0].values_at(0, 2, 1), sizes[0]])
      expect(up.bounds.max.z).to be_within(1e-5).of(before.bounds.max.y)
      expect([up, back].map { |scene| scene.volume.round(4) }.uniq).to eq([before.volume.round(4)])
    end

    it "converts a model, in a pose and a unit" do
      expect(riggle("convert", "tent.obj", "tent.glb", "--scale", "1000").first).to eq("tent.glb\n")
      expect(Riggle.load("tent.glb").bounds.max.to_a).to eq([1000.0, 2000.0, 3000.0])
      riggle("convert", "tent.obj", "tent.3mf", "--scale", "10")
      expect(Riggle.load("tent.3mf").bounds.max.to_a).to eq(Riggle.load("tent.obj").bounds.max.to_a.map { |value| value * 10 })
      expect(riggle("info", "tent.3mf").first).to include("triangles")
      pictures = [%w[tent.3mf a.png], %w[tent.3mf z.png --up z], %w[tent.3mf y.png --up y]].map { |arguments| riggle("render", *arguments, "--size", "60x40").then { File.binread(arguments[1]) } }
      expect([pictures[0] == pictures[1], pictures[0] == pictures[2]]).to eq([true, false])
      riggle("convert", "move.gltf", "move.stl", "--clip", "fall", "--time", "2")
      expect(Riggle.load("move.stl").bounds.min.to_a).to eq([0.0, 4.0, 0.0])
    end

    it "writes a picture to the standard output" do
      output, _, status = riggle("render", "tent.obj", "-", "--size", "20x10")
      image = Tessel::PNG.decode(output.b)
      expect([status.success?, image.width, image.height, File.exist?("-")]).to eq([true, 20, 10, false])
    end

    it "draws lines around the triangles" do
      File.write("square.obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n")
      arguments = ["render", "square.obj", "square.png", "--size", "60x60", "--turn", "0", "--tilt", "0", "--edges", "#ff0000"]
      require "rbgl"
      unless RBGL::Engine::Pipeline.method_defined?(:depth_bias=)
        expect(riggle(*arguments)[1]).to include("needs rbgl 1.5.0")
        next
      end
      riggle(*arguments)
      image = Tessel.read("square.png")
      red = 60.times.map { |x| 60.times.count { |y| (pixel = image[x, y]) && pixel[0] > pixel[1] + 60 } }

      # The diagonal is one point of a column, and the sides of the square are whole columns.
      expect(red[10...50]).to all(be_between(3, 8))
      expect(red.max).to be > 50
    end

    it "draws a model from the side that the options choose" do
      # The front is red, the back is blue, and the top is green.
      corners = { "1 0 0" => [[-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]], "0 0 1" => [[-1, -1, -1], [-1, 1, -1], [1, 1, -1], [1, -1, -1]], "0 1 0" => [[-1, 1, 1], [1, 1, 1], [1, 1, -1], [-1, 1, -1]] }
      lines = corners.flat_map { |color, square| square.map { |corner| "v #{corner.join(" ")} #{color}" } }
      File.write("box.obj", [*lines, "f 1 2 3 4", "f 5 6 7 8", "f 9 10 11 12"].join("\n"))

      { %w[--turn 0 --tilt 0] => 0, %w[--turn 180 --tilt 0] => 2, %w[--tilt 90] => 1, %w[--tilt 90 --up z] => 0 }.each do |options, channel|
        expect(riggle("render", "box.obj", "box.png", "--size", "40x30", *options).first).to eq("box.png\n")
        image = Tessel.read("box.png")
        expect([image.width, image.height, image[0, 0]]).to eq([40, 30, [0, 0, 0, 0]])
        expect(image[20, 15].each_with_index.select { |value, _| value > 100 }.map(&:last)).to eq([channel, 3])
      end

      expect(riggle("render", "box.obj", "views.png", "--size", "81x60", "--views", "--turn", "180", "--tilt", "0").first).to eq("views.png\n")
      views = Tessel.read("views.png")
      expect([views.width, views.height, views[0, 0]]).to eq([81, 60, [0, 0, 0, 0]])
      # From above, from the back as the options say, from the front, and from the right, where the box is open.
      seen = [[20, 15], [60, 15], [20, 45], [60, 45]].map { |x, y| views[x, y].each_with_index.select { |value, _| value > 100 }.map(&:last) }
      expect(seen).to eq([[1, 3], [2, 3], [0, 3], []])
      expect(riggle("render", "box.obj", "-", "--size", "20x20", "--views").first.b).to start_with("\x89PNG".b)
      expect(riggle("view", "box.obj", "--views")[1]).to eq("riggle: invalid option: --views\n")

      # The files of an OBJ model hold its picture and how clear it is.
      Tessel::Image.new(2, 2, fill: [0, 0, 240, 255]).write("blue.png")
      File.write("card.mtl", "newmtl card\nKd 1 1 1\nd 0.5\nmap_Kd blue.png\n")
      File.write("card.obj", "mtllib card.mtl\nusemtl card\nv -1 -1 0\nv 1 -1 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n")
      riggle("render", "card.obj", "card.png", "--size", "40x30")
      expect(Tessel.read("card.png")[20, 18]).to match([0, 0, be > 150, be_within(1).of(128)])
      File.write("card.mtl", File.read("card.mtl").sub("d 0.5", "d 0"))
      riggle("render", "card.obj", "card.png", "--size", "40x30")
      expect(Tessel.read("card.png")[20, 18]).to match([0, 0, be > 150, 255])
      File.write("blue.png", "nothing")
      expect(riggle("render", "card.obj", "card.png", "--size", "40x30")[1]).to start_with("Riggle: drew without a texture: ")

      # A glow is as bright on the side that no light reaches.
      File.write("lamp.mtl", "newmtl lamp\nKd 0 0 0\nKe 0 1 0\n")
      File.write("lamp.obj", "mtllib lamp.mtl\nusemtl lamp\nv -1 -1 0\nv 1 -1 0\nv 0 1 0\nf 1 2 3\n")
      riggle("render", "lamp.obj", "lamp.png", "--size", "40x30", "--background", "#102030")
      lamp = Tessel.read("lamp.png")
      expect([lamp[0, 0], lamp[20, 18]]).to eq([[16, 32, 48, 255], [0, 255, 0, 255]])

      expect(riggle("render", "lamp.obj", "lamp.png", "--background", "nope")[1]).to start_with("riggle: color must be ")

      riggle("render", "lamp.obj", "lamp.png", "--size", "40x30", "--background", "tomato")
      expect(Tessel.read("lamp.png")[0, 0]).to eq([255, 99, 71, 255])
    end

    it "shows a model in a window that the mouse and the keys control" do
      # Stands in for a window. It prints the colors in the middle and at the edge of each picture, and the size and the first pixel of the model.
      File.write("window.rb", <<~RUBY)
        require "rbgl"
        class ScriptedBackend < RBGL::GUI::Backend
          def initialize = super(80, 60, "")
          def poll_events
            sleep(0.03)
            @events = File.exist?("events.rb") ? eval(File.read("events.rb")) : [] unless @events
            Array(@events.shift).map { |event| RBGL::GUI::Event.new(event[:type], **event.except(:type)) }
          end
          def present(picture)
            pixels = picture.to_rgba_bytes.unpack("L*")
            puts [pixels[30 * 80 + 40], pixels[0]].map { |pixel| "%06x" % (pixel & 0xffffff) }.join(" ") + " \#{pixels.count { |pixel| pixel != pixels[0] }} \#{pixels.index { |pixel| pixel != pixels[0] }}"
          end
          def wait_events(_timeout = nil) = sleep(0.25)
          def should_close? = false
          def close = puts("closed")
        end
        RBGL::GUI::BackendFactory.define_singleton_method(:build) { |*, **| ScriptedBackend.new }
      RUBY
      show = lambda do |file, *steps, **options|
        File.write("events.rb", [[], *steps, [], [], [{ type: :key_press, key: :q }]].inspect)
        output, error, status = Open3.capture3(RbConfig.ruby, "-I#{File.expand_path("../lib", __dir__)}", "-r./window.rb", File.expand_path("../exe/riggle", __dir__), "view", file, "--size", "80x60", *options[:with])
        expect([error, status.exitstatus, output.lines.last]).to eq(["", 0, "closed\n"])
        output.lines[0...-1].map { |line| line.split.then { |middle, edge, *numbers| [middle, edge, *numbers.map(&:to_i)] } }
      end
      # The front is red, the left side is green, and the top is blue.
      sides = { "1 0 0" => [[-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]], "0 1 0" => [[-1, -1, -1], [-1, -1, 1], [-1, 1, 1], [-1, 1, -1]], "0 0 1" => [[-1, 1, 1], [1, 1, 1], [1, 1, -1], [-1, 1, -1]] }
      File.write("box.obj", [*sides.flat_map { |color, square| square.map { |corner| "v #{corner.join(" ")} #{color}" } }, "f 1 2 3 4", "f 5 6 7 8", "f 9 10 11 12"].join("\n"))
      seen = ->(*steps) { show.call("box.obj", *steps, with: %w[--turn 0 --tilt 0 --background #000000]).map { |middle, edge, count, _| [%w[red green blue][[4, 2, 0].index { |place| middle[place] != "0" }], edge, count] } }
      key = ->(name, times = 1) { Array.new(times) { { type: :key_press, key: name } } }

      still = seen.call
      # The coarse picture and the fine one.
      expect(still.map { |color, edge, _| [color, edge] }).to eq([%w[red 000000]] * 2)
      expect(seen.call(key.call(:right, 9)).last.first).to eq("green")
      expect(seen.call(key.call(:down, 12)).last.first).to eq("blue")
      expect(seen.call([{ type: :mouse_press, x: 20, y: 30 }, { type: :mouse_move, x: 60, y: 30 }, { type: :mouse_release, x: 60, y: 30 }, { type: :mouse_move, x: 0, y: 0 }]).last.first).to eq("green")
      expect(seen.call([{ type: :key_press, key: :semicolon, char: "+" }]).last.last).to be > still.last.last * 1.4
      expect(seen.call([{ type: :scroll, dx: 0, dy: -20.0 }]).last.last).to be < still.last.last

      falling = show.call("move.gltf", *Array.new(12, []), with: %w[--clip fall])
      # It moves down through a picture that stands still.
      expect(falling.map(&:last).each_cons(2)).to all(satisfy { |before, after| after >= before })
      expect(falling.last.last).to be > falling.first.last
    end

    it "names what is wrong" do
      File.binwrite("photo.png", "\x89PNG\r\n")
      {
        ["render", "tent.obj", "tent.gif"] => "the image must end in .png, .jpg, or .jpeg",
        ["render", "tent.obj", "tent.png", "--size", "0x9"] => "invalid argument: --size 0x9",
        ["convert", "tent.obj", "tent.fbx"] => "the output must end in .glb, .obj, .stl, .ply, or .3mf",
        ["convert", "tent.obj", "tent.stl", "--time", "1"] => "the model has no animation",
        ["convert", "move.gltf", "move.stl", "--clip", "run"] => "unknown clip: run; the model has fall",
        ["convert", "tent.obj", "tent.stl", "--scale", "0"] => "--scale must be greater than 0",
        ["convert", "tent.obj", "tent.stl", "--triangles", "0"] => "--triangles must be greater than 0",
        ["view", "tent.obj", "move.gltf"] => "view needs one file",
        ["view", "tent.obj", "--clip", "fall"] => "the model has no animation",
        ["info", "photo.png"] => "photo.png is not an OBJ, glTF, STL, PLY, or 3MF file",
        ["info", "none.obj"] => "no such file: none.obj"
      }.each do |arguments, message|
        _, error, status = riggle(*arguments)
        expect([error, status.exitstatus]).to eq(["riggle: #{message}\n", 1])
      end
    end
  end

  it "explains vertices that are not finite" do
    Dir.mktmpdir do |dir|
      obj, glb = %w[a.obj a.glb].map { |name| File.join(dir, name) }
      File.write(obj, "v 0 0 0\nv 1 0 0\nv 0 1e999 0\nf 1 2 3\n")
      expect { Riggle.load(obj) }.to raise_error(ArgumentError, "OBJ vertices must be finite")

      faces = [[0, 1, 2]]
      expect { Riggle.mesh([[0, 0, 0], [1, 0, 0], [0, 1e39, 0]], faces).write_glb(glb) }.to raise_error(ArgumentError, "the model is too large for a GLB file")

      Riggle.mesh([[0, 0, 0], [1, 0, 0], [0, 7.5, 0]], faces).write_glb(glb)
      bytes = File.binread(glb)
      place = bytes.rindex([7.5].pack("e"))
      bytes[place, 4] = [Float::NAN].pack("e")
      File.binwrite(glb, bytes)
      expect { Riggle.load(glb) }.to raise_error(ArgumentError, "glTF vertices must be finite")
    end
  end
end
