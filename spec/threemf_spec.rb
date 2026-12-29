# frozen_string_literal: true

require "zlib"

RSpec.describe "3MF files" do
  around { |example| Dir.mktmpdir { |directory| Dir.chdir(directory) { example.run } } }

  core = 'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"'
  extensions = 'xmlns:m="http://schemas.microsoft.com/3dmanufacturing/material/2015/02" xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06"'

  # Packs files by the description of the format. Names in deflated: are compressed.
  def zip(name, files, deflated: [], sizes: {})
    data = "".b
    directory = files.map do |file, bytes|
      packed = deflated.include?(file) ? Zlib::Deflate.new(9, -15).deflate(bytes, Zlib::FINISH) : bytes
      fields = [20, 0, deflated.include?(file) ? 8 : 0, 0, 0, Zlib.crc32(bytes), packed.bytesize, sizes.fetch(file, bytes.bytesize), file.bytesize, 0].pack("vvvvvVVVvv")
      offset = data.bytesize
      data << "PK\x03\x04".b << fields << file.b << packed.b
      "PK\x01\x02".b + [20].pack("v") + fields + [0, 0, 0, 0, offset].pack("vvvVV") + file.b
    end.join
    File.binwrite(name, data + directory + "PK\x05\x06".b + [0, 0, files.length, files.length, directory.bytesize, data.bytesize, 0].pack("vvvvVVv"))
    name
  end

  define_method(:model) { |inside, unit: "millimeter"| %(<?xml version="1.0"?>\n<model unit="#{unit}" #{core} #{extensions}>#{inside}</model>) }

  def load(xml, others = {}, **options) = Riggle.load(zip("a.3mf", { "3D/3dmodel.model" => xml, **others }), **options)

  def mesh(triangles = '<triangle v1="0" v2="1" v3="2"/>')
    %(<mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="2" z="0"/><vertex x="0" y="0" z="3"/></vertices><triangles>#{triangles}</triangles></mesh>)
  end

  def single(triangles, resources = "", attributes = "")
    %(<resources>#{resources}<object id="9" #{attributes}>#{mesh(triangles)}</object></resources><build><item objectid="9"/></build>)
  end

  def points(primitive) = primitive.positions.map(&:to_a)

  it "places objects and their parts, in millimeters" do
    scene = load(model(<<~XML, unit: "inch"))
      <!-- <object id="1"> --><resources>
        <object id="1" name="tip &amp; top">#{mesh}</object>
        <object id="2" name="pair"><components>
          <component objectid="1" transform="0 1 0 -1 0 0 0 0 1 10 20 30"/><component objectid='1'/>
        </components></object>
        <object id="3">#{mesh}</object>
      </resources><build><item objectid="2" transform="2 0 0 0 2 0 0 0 2 0 0 1"/><item objectid="1"/></build>
    XML
    expect(scene.nodes.map(&:name)).to eq(["pair", "tip & top", "tip & top", "tip & top"])
    expect(scene.nodes.map(&:children)).to eq([[1, 2], [], [], []])
    expect(scene.meshes.length).to eq(1)
    turned, scaled, plain = scene.world_primitives.map { |primitive| points(primitive).map { |point| point.map { |value| (value / 25.4).round(9) } } }
    # A point p becomes p * matrix: (x, y, z) turns into (10 - y, 20 + x, 30 + z), and then doubles.
    expect(turned).to eq([[20, 40, 61], [20, 42, 61], [16, 40, 61]])
    expect(scaled).to eq([[0, 0, 1], [2, 0, 1], [0, 4, 1]])
    expect(plain).to eq([[0, 0, 0], [1, 0, 0], [0, 2, 0]])
  end

  it "follows the links to the model and to parts in other files, packed or not" do
    links = %(<Relationships><Relationship Id="t" Type="thumbnail" Target="/x.png"/><Relationship Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel" Target="/3D/main.model" Id="r"/></Relationships>)
    main = model(%(<resources><object id="1"><components><component p:path="/3D/Objects/part.model" objectid="1"/></components></object></resources><build><item objectid="1"/></build>))
    part = model(%(<resources><object id="1" name="inner">#{mesh}</object></resources><build/>))
    files = { "_rels/.rels" => links, "3D/main.model" => main, "3D/Objects/part.model" => part }
    scenes = [[], files.keys].map { |deflated| Riggle.load(zip("a.3mf", files, deflated: deflated)) }
    expect(scenes.map { |scene| [scene.nodes.map(&:name), points(scene.world_primitives.first)] }).to eq([[[nil, "inner"], [[0, 0, 0], [1, 0, 0], [0, 2, 0]]]] * 2)
  end

  it "reads the prefix and the order of attributes that a file chooses" do
    xml = %(<c:model xmlns:c="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><c:resources><c:object id="1"><c:mesh><c:vertices><c:vertex z="3" y="2" x="1e1"/><c:vertex x='0' y='0' z='0'/><c:vertex x="4" y="5" z="6"></c:vertex></c:vertices><c:triangles><c:triangle v3="0" v2="1" v1="2"/></c:triangles></c:mesh></c:object></c:resources><c:build><c:item objectid="1"/></c:build></c:model>)
    primitive = load(xml).meshes.first.primitives.first
    expect([points(primitive), primitive.indices]).to eq([[[10, 2, 3], [0, 0, 0], [4, 5, 6]], [2, 1, 0]])
  end

  it "gives triangles the color of the object or their own" do
    bases = '<basematerials id="1"><base name="red one" displaycolor="#FF0000"/><base name="glass" displaycolor="#0000FF80"/></basematerials>'
    colors = '<m:colorgroup id="2"><m:color color="#00FF00"/><m:color color="#FFFFFF"/><m:color color="#000000"/></m:colorgroup>'
    scene = load(model(single('<triangle v1="0" v2="1" v3="2"/><triangle v1="0" v2="1" v3="3" p1="0"/><triangle v1="0" v2="2" v3="3" pid="2" p1="0"/><triangle v1="1" v2="2" v3="3" pid="2" p1="0" p2="1" p3="2"/>', bases + colors, 'pid="1" pindex="1"')))
    parts = scene.meshes.first.primitives
    expect(parts.map { |part| [part.material.name, part.material.base_color_factor.map { |value| (value * 255).round }, part.positions.values_at(*part.indices).map(&:to_a)] }).to eq([
      ["glass", [0, 0, 255, 128], [[0, 0, 0], [1, 0, 0], [0, 2, 0]]],
      ["red one", [255, 0, 0, 255], [[0, 0, 0], [1, 0, 0], [0, 0, 3]]],
      [nil, [255, 255, 255, 255], [[0, 0, 0], [0, 2, 0], [0, 0, 3], [1, 0, 0], [0, 2, 0], [0, 0, 3]]]
    ])
    expect(parts.map { |part| part.colors&.map(&:to_a) }).to eq([nil, nil, [[0, 1, 0, 1], [0, 1, 0, 1], [0, 1, 0, 1], [0, 1, 0, 1], [1, 1, 1, 1], [0, 0, 0, 1]]])
    expect(scene.materials.length).to eq(3)
  end

  it "mixes composite materials, and covers colors with later layers" do
    resources = <<~XML
      <basematerials id="1"><base name="a" displaycolor="#FF0000"/><base name="b" displaycolor="#0000FF"/></basematerials>
      <m:compositematerials id="2" matid="1" matindices="0 1"><m:composite values="3 1"/></m:compositematerials>
      <m:colorgroup id="3"><m:color color="#00FF00"/></m:colorgroup>
      <m:multiproperties id="4" pids="1 3"><m:multi pindices="1 0"/></m:multiproperties>
      <m:multiproperties id="5" pids="1 2" blendmethods="multiply"><m:multi pindices="1 0"/></m:multiproperties>
    XML
    colors = [2, 4, 5].map { |group| load(model(single(%(<triangle v1="0" v2="1" v3="2" pid="#{group}" p1="0"/>), resources))).materials.map { |material| [material.name, material.base_color_factor] } }
    expect(colors).to eq([[[nil, [0.75, 0, 0.25, 1]]], [[nil, [0, 1, 0, 1]]], [["b", [0, 0, 0.25, 1]]]])
  end

  it "reads textures, whose places count from the bottom" do
    require "tessel"
    Tessel::Image.new(2, 1).tap { |image| image[1, 0] = [255, 0, 0, 255] }.write("dot.png")
    resources = '<m:texture2d id="1" path="/3D/dot.png" contenttype="image/png"/><m:texture2dgroup id="2" texid="1"><m:tex2coord u="0" v="0"/><m:tex2coord u="1" v="0.25"/><m:tex2coord u="0" v="1"/></m:texture2dgroup><m:colorgroup id="3"><m:color color="#0000FF"/></m:colorgroup>
                 <m:multiproperties id="4" pids="3 2 2"><m:multi pindices="0 0 1"/><m:multi/><m:multi pindices="0 1 2"/></m:multiproperties>'
    scene = load(model(single('<triangle v1="0" v2="1" v3="2" pid="2" p1="0" p2="1" p3="2"/><triangle v1="0" v2="1" v3="3" pid="2" p1="0" p2="1" p3="2"/>', resources)), { "3D/dot.png" => File.binread("dot.png") })
    part = scene.meshes.first.primitives.first
    expect([part.uvs.map(&:to_a), points(part), part.indices]).to eq([[[0, 1], [1, 0.75], [0, 0], [0, 0]], [[0, 0, 0], [1, 0, 0], [0, 2, 0], [0, 0, 3]], [0, 1, 2, 0, 1, 3]])
    layered = load(model(single('<triangle v1="0" v2="1" v3="2" pid="4" p1="0" p2="1" p3="2"/>', resources)), { "3D/dot.png" => File.binread("dot.png") })
    expect(layered.world_primitives.map { |primitive| [primitive.uvs.map(&:to_a), primitive.colors] }).to eq([[[[1, 0.75], [0, 1], [0, 0]], nil]])
    layered.write_glb("layered.glb")
    [layered, Riggle.load("layered.glb")].each do |scene|
      image = scene.materials.first.base_color_texture.image
      expect([image[0, 0].to_a, image[1, 0].to_a]).to eq([[0, 0, 255, 255], [255, 0, 0, 255]])
    end
    expect(part.material.base_color_texture.image[1, 0].to_a).to eq([255, 0, 0, 255])
  end

  it "makes normals when asked" do
    expect(load(model(single('<triangle v1="0" v2="1" v3="2"/>'))).world_primitives.first.normals).to be_nil
    expect(load(model(single('<triangle v1="0" v2="1" v3="2"/>')), normals: :flat).world_primitives.first.normals.map(&:to_a)).to eq([[0, 0, 1]] * 3)
  end

  it "explains files that it cannot read" do
    {
      single('<triangle v1="0" v2="1" v3="7"/>') => "a triangle of the 3MF file has a vertex that is missing",
      single('<triangle v1="0" v2="1"/>') => "invalid triangle in the 3MF file",
      single('<triangle v1="0" v2="1" v3="2" pid="1" p1="4"/>', '<basematerials id="1"><base name="a" displaycolor="#FF0000"/></basematerials>') => "a triangle of the 3MF file has a color that is missing",
      single("", '<basematerials id="1"><base name="a" displaycolor="red"/></basematerials>') => 'invalid color of a 3MF file: "red"',
      single("") => "the 3MF file has no triangles",
      single("").sub('x="1"', 'x="one"') => 'invalid number in the 3MF file: "one"',
      "<build/>" => "the 3MF file has nothing to build",
      '<build><item objectid="5"/></build>' => "the 3MF file has no object 5",
      '<build><item objectid="5" transform="1 2"/></build>' => "a transform of a 3MF file needs 12 numbers, got 2",
      '<resources><object id="1"><components><component objectid="1"/></components></object></resources><build><item objectid="1"/></build>' => "object 1 of the 3MF file contains itself"
    }.each { |inside, message| expect { load(model(inside)) }.to raise_error(ArgumentError, a_string_including(message)) }
    expect { load(model("", unit: "mile")) }.to raise_error(ArgumentError, /unknown unit of a 3MF file: mile/)
    expect { load("<html/>") }.to raise_error(ArgumentError, /is not a model/)
    expect { Riggle.load(zip("a.3mf", { "x" => "" })) }.to raise_error(ArgumentError, %r{the 3MF file has no 3D/3dmodel.model})
  end

  it "stops at a few lines that ask for billions of parts" do
    objects = (1..40).map { |number| %(<object id="#{number}"><components>#{%(<component objectid="#{number - 1}"/>) * 2}</components></object>) }.join
    expect { load(model(%(<resources><object id="0">#{mesh}</object>#{objects}</resources><build><item objectid="40"/></build>))) }.to raise_error(ArgumentError, /more than 100000 parts/)
  end

  it "explains damaged archives" do
    xml = model(single('<triangle v1="0" v2="1" v3="2"/>'))
    path = "3D/3dmodel.model"
    whole = File.binread(zip("a.3mf", { path => xml }, deflated: [path]))
    broken = ->(data) { File.binwrite("b.3mf", data).then { Riggle.load("b.3mf") } }
    expect { broken.call(whole[0, 100]) }.to raise_error(ArgumentError, /the ZIP archive is truncated/)
    expect { broken.call("") }.to raise_error(ArgumentError, /the ZIP archive is truncated/)
    expect { broken.call(whole.dup.tap { |data| data.setbyte(60, data.getbyte(60) ^ 255) }) }.to raise_error(ArgumentError, /the ZIP archive is damaged/)
    [10, 1 << 29].each { |size| expect { Riggle.load(zip("a.3mf", { path => xml }, deflated: [path], sizes: { path => size })) }.to raise_error(ArgumentError, /the ZIP archive is damaged/) }
    expect { Riggle.load(zip("a.3mf", { path => xml }, sizes: { path => 1 << 31 })) }.to raise_error(ArgumentError, /too large/)
  end

  describe "writing" do
    def corners(scene) = scene.world_primitives.flat_map { |primitive| primitive.positions.values_at(*primitive.indices).map { |point| point.to_a.map { |value| value.round(6) } }.each_slice(3).to_a }

    it "keeps the triangles, and joins corners at the same place" do
      square = Riggle.mesh([[0, 0, 0], [1.5, 0, 0], [1.5, 2, 0], [0, 0, 0], [1.5, 2, 0], [0, 2, -0.0]], [[0, 1, 2], [3, 4, 5]])
      expect(square.write_3mf("square.3mf")).to eq("square.3mf")
      back = Riggle.load("square.3mf")
      expect(corners(back)).to eq(corners(square))
      expect(back.world_primitives.map { |primitive| primitive.positions.length }).to eq([4])
      expect([back.materials, back.nodes.length]).to eq([[], 1])
    end

    it "keeps the colors of materials and vertices" do
      red = Riggle::Material.new(name: "a <b> & \"c\"", base_color_factor: [1, 0, 0, 0.5])
      points = [[0, 0, 0], [1, 0, 0], [0, 1, 0]]
      flat = Riggle.mesh(points, [[0, 1, 2]], material: red).meshes.first.primitives
      shaded = Riggle.mesh(points.map { |x, y, z| [x, y, z + 1] }, [[0, 1, 2]], colors: [[1, 0, 0], [0, 1, 0], [0, 0, 1]]).meshes.first.primitives
      Riggle::ThreeMF.write("a.3mf", flat + shaded)
      first, second = Riggle.load("a.3mf").world_primitives
      expect([first.material.name, first.material.base_color_factor.map { |value| (value * 255).round }]).to eq(["a <b> & \"c\"", [255, 0, 0, 128]])
      expect(second.colors.map(&:to_a)).to eq([[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1]])
    end

    it "refuses models that a printer cannot use" do
      expect { Riggle.mesh([[0, 0, 0]], []).write_3mf("a.3mf") }.to raise_error(ArgumentError, /there are no triangles to write/)
      expect(File.exist?("a.3mf")).to be(false)
    end
  end
end
