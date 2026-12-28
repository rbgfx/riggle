# frozen_string_literal: true

require "riggle/preview"

RSpec.describe "Riggle::Preview" do
  # A square of two units around the center, which faces the viewer at turn 0 and tilt 0.
  def square(depth: 0, size: 1, **options)
    corners = [[-size, -size, depth], [size, -size, depth], [size, size, depth], [-size, size, depth]]
    Riggle.mesh(corners, [[0, 1, 2, 3]], **options).world_primitives
  end

  def draw(primitives, **options)
    Riggle::Preview.render(primitives, width: 27, height: 27, turn: 0, tilt: 0, smoothing: 1, **options)
  end

  def pixel(picture, x = picture.width / 2, y = picture.height / 2) = picture.get_pixel(x, y).to_a.map { |value| (value * 255).round }

  # The columns and the rows of the pixels that are not transparent.
  def extent(picture)
    drawn = picture.each_packed_pixel.with_index.select { |value, _| value.positive? }.map { |_, index| index.divmod(picture.width).reverse }
    drawn.transpose.map(&:minmax)
  end

  def material(**options) = Riggle::Material.new(base_color_factor: [1, 1, 1, 1], unlit: true, **options)

  def picture_of(*rows) = Riggle::TextureRef.new(image: Tessel::Image.from_rgba(rows.first.length, rows.length, rows.flatten.pack("C*")))

  # The light comes from the viewer, from 0.7 above and 0.5 to the left, and a third of it from all sides.
  def shade(normal, toward: [0, 0, 1], above: [0, 1, 0], right: [1, 0, 0])
    light = toward.zip(above, right).map { |ahead, up, side| ahead + 0.7 * up - 0.5 * side }
    length = Math.sqrt(light.sum { |value| value * value })
    0.35 + 0.65 * (normal.zip(light).sum { |one, other| one * other } / length).clamp(0, 1)
  end

  it "fills a picture with a model but for a margin of 8 percent" do
    # The square is 100 of 108 pixels high.
    { [108, 108] => [[4, 103], [4, 103]], [216, 108] => [[58, 157], [4, 103]], [108, 216] => [[4, 103], [58, 157]] }.each do |(width, height), sides|
      expect(extent(draw(square, width: width, height: height))).to eq(sides)
    end
    # The nearest part of a deep model decides, and vertices that nothing uses do not.
    deep = square(depth: 1) + square(depth: -9)
    lone = square.first.dup.tap { |primitive| primitive.positions += [Riggle::Vec3.new(x: 0, y: 90, z: 0)] }
    expect(extent(draw(deep, width: 108, height: 108))).to eq([[4, 103], [4, 103]])
    expect(extent(draw([lone], width: 108, height: 108))).to eq([[4, 103], [4, 103]])
    expect(extent(draw(square, width: 108, height: 108, zoom: 0.5))).to eq([[29, 78], [29, 78]])
    # A model without indices or away from the origin looks the same.
    loose = Riggle::Primitive.new(positions: square.first.positions.values_at(0, 1, 2, 0, 2, 3).map { |point| point + Riggle::Vec3.new(x: 50, y: -20, z: 7) })
    expect(extent(draw([loose], width: 108, height: 108))).to eq([[4, 103], [4, 103]])
  end

  it "shows a given space at the same scale from every side" do
    corner = Riggle::Vec3.new(x: 2, y: 2, z: 2)
    space = Riggle::Bounds.new(min: corner * -1, max: corner)
    slope = Math.tan(Math::PI / 12)
    [[432, 432, slope / 1.08], [216, 108, slope / 1.08], [108, 216, slope / 1.08 / 2]].each do |width, height, reach|
      # The sphere around the space touches the margin.
      distance = Math.sqrt(12) / Math.sin(Math.atan(reach))
      half = height / 2 / slope / distance
      [[0, 0], [90, 0], [0, 90]].each do |turn, tilt|
        flat = square.first.dup.tap { |primitive| primitive.positions = primitive.positions.map { |point| turn == 90 ? Riggle::Vec3.new(x: 0, y: point.y, z: point.x) : tilt == 90 ? Riggle::Vec3.new(x: point.x, y: 0, z: point.y) : point } }
        columns, rows = extent(draw([flat], width: width, height: height, turn: turn, tilt: tilt, bounds: space))
        expect(columns.last - columns.first + 1).to be_within(1.01).of(2 * half)
        expect(rows.last - rows.first + 1).to be_within(1.01).of(2 * half)
        expect([columns.sum, rows.sum]).to match([be_within(1).of(width - 1), be_within(1).of(height - 1)])
      end
    end
  end

  it "shows a space away from the origin like one around it" do
    corner = Riggle::Vec3.new(x: 2, y: 2, z: 2)
    away = Riggle::Vec3.new(x: 40, y: -30, z: 20)
    moved = square.first.dup.tap { |primitive| primitive.positions = primitive.positions.map { |point| point + away } }
    pictures = [[square, corner * -1, corner], [[moved], away - corner, away + corner]].map { |primitives, min, max| extent(draw(primitives, width: 200, height: 200, bounds: Riggle::Bounds.new(min: min, max: max))) }
    expect(pictures.uniq.length).to eq(1)
  end

  it "shows the back of a deep model" do
    post = Riggle.mesh([[-0.1, -1, 0], [0.1, -1, 0], [0.1, 1, 0], [-0.1, 1, 0]], [[0, 1, 2, 3]], material: material).world_primitives
    deep = post + square(depth: -100, size: 20, material: material(base_color_factor: [1, 0, 0, 1]))
    picture = draw(deep)
    expect([pixel(picture), pixel(picture, 18, 13)]).to eq([[255] * 4, [255, 0, 0, 255]])
  end

  it "keeps the colors of a material within their range" do
    odd = ->(factor, **options) { pixel(draw(square(material: Riggle::Material.new(base_color_factor: factor, unlit: true, **options)), linear_colors: false)) }
    expect(odd.call([-0.5, 7, 1, 1])).to eq([0, 255, 255, 255])
    expect(pixel(draw(square(material: material(base_color_factor: [-0.5, 7, 0, 1], emissive: [-3, 0.2, 9]))))).to eq([0, 255, 255, 255])
    expect(odd.call([0, 1, 0], alpha_mode: "BLEND")).to eq([0, 255, 0, 255])
    expect(odd.call(nil, alpha_mode: "BLEND")).to eq([255] * 4)
    expect(odd.call([0, 0, 0, 1], emissive: [-3, 9, 0.2])).to eq([0, 255, 51, 255])
    # An empty normal is the same as a full light.
    gray = square(material: Riggle::Material.new(base_color_factor: [0.4, 0.4, 0.4, 1])).first.tap { |primitive| primitive.normals = [Riggle::Vec3.new(x: 0, y: 0, z: 0)] * 4 }
    expect(pixel(draw([gray], linear_colors: false))).to eq([102, 102, 102, 255])
    # The colors of the vertices make a material translucent.
    glass = square(material: Riggle::Material.new(alpha_mode: "BLEND", unlit: true), colors: [[1, 1, 1, 0.4]] * 4)
    expect(pixel(draw(glass)).last).to eq(102)
  end

  it "shows what is behind a translucent part of the same primitive" do
    corners = [0, -1].flat_map { |depth| [[-1, -1, depth], [1, -1, depth], [1, 1, depth], [-1, 1, depth]] }
    glass = Riggle.mesh(corners, [[0, 1, 2, 3], [4, 5, 6, 7]], material: material(base_color_factor: [1, 1, 1, 0.5])).world_primitives
    expect(pixel(draw(glass)).last).to be_within(1).of(191)
  end

  it "draws a shape without texture coordinates in its color" do
    red = material(base_color_texture: picture_of([[255, 0, 0, 255]]), emissive_texture: picture_of([[255, 0, 0, 255]]), emissive: [0.1, 0, 0])
    bare = square(material: red)
    painted = square(depth: -5, size: 0.1, material: red, uvs: [[0, 0]] * 4)
    expect(pixel(draw(bare + painted))).to eq([255] * 4)
  end

  it "looks from the side that the angles say, with either axis up" do
    # Each side of a box has a color: right, left, top, bottom, front, and back.
    colors = [[1, 0, 0], [0, 1, 1], [0, 1, 0], [1, 0, 1], [0, 0, 1], [1, 1, 0]]
    sides = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
    box = sides.zip(colors).map do |side, color|
      first, second = sides.values_at(0, 2, 4).reject { |axis| axis.zip(side).any? { |a, b| a * b != 0 } }
      corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map { |u, v| side.zip(first, second).map { |middle, a, b| middle + u * a + v * b } }
      Riggle.mesh(corners, [[0, 1, 2, 3]], material: material(base_color_factor: [*color, 1])).world_primitives.first
    end
    seen = lambda do |**options|
      color = pixel(Riggle::Preview.render(box, width: 9, height: 9, smoothing: 1, **options)).first(3).map { |value| value / 255 }
      sides[colors.index(color)]
    end

    expect([0, 90, 180, 270].map { |turn| seen.call(turn: turn, tilt: 0) }).to eq([[0, 0, 1], [1, 0, 0], [0, 0, -1], [-1, 0, 0]])
    expect([90, -90].map { |tilt| seen.call(turn: 0, tilt: tilt) }).to eq([[0, 1, 0], [0, -1, 0]])
    expect([0, 90, 180, 270].map { |turn| seen.call(turn: turn, tilt: 0, up: :z) }).to eq([[0, -1, 0], [1, 0, 0], [0, 1, 0], [-1, 0, 0]])
    expect([90, -90].map { |tilt| seen.call(turn: 0, tilt: tilt, up: :z) }).to eq([[0, 0, 1], [0, 0, -1]])
  end

  it "keeps the top of a model up while it turns and tilts" do
    flag = Riggle.mesh([[0, 0, 0], [0, 4, 0], [0.4, 4, 0], [0.4, 0, 0]], [[0, 1, 2, 3]], colors: [[0, 0, 0], [1, 1, 1], [1, 1, 1], [0, 0, 0]], material: material).world_primitives
    turned = flag.map { |primitive| primitive.dup.tap { |copy| copy.positions = copy.positions.map { |point| Riggle::Vec3.new(x: point.x, y: -point.z, z: point.y) } } }
    [[0, 0], [30, 20], [200, 60], [-50, -60]].each do |turn, tilt|
      pictures = [draw(flag, turn: turn, tilt: tilt), draw(turned, turn: turn, tilt: tilt, up: :z)]
      pictures.each do |picture|
        column = Array.new(27) { |y| pixel(picture, 13, y) }.reject { |color| color.last.zero? }.map(&:first)
        expect(column.first).to be > 200
        expect(column.last).to be < 100
      end
      expect(pictures.map(&:to_rgba_bytes).uniq.length).to eq(1)
    end
  end

  it "lights a surface from above on the left, on both of its sides" do
    root = Math.sqrt(0.5)
    { [0, 0, 1] => [0, 0], [0, root, root] => [0, 45], [0, -root, root] => [0, -45], [-root, 0, root] => [-45, 0], [root, 0, root] => [45, 0] }.each do |normal, (turn, tilt)|
      # Looking at a square from an angle is the same as turning the square.
      sine, cosine = Math.sin(turn * Math::PI / 180), Math.cos(turn * Math::PI / 180)
      up = [Math.sin(tilt * Math::PI / 180), Math.cos(tilt * Math::PI / 180)]
      seen = [-sine * up[1], -up[0], cosine * up[1]]
      expect(seen.last).to be_within(1e-9).of(normal.last)
      [square, square(normals: :flat)].each do |primitives|
        [1, -1].each do |side|
          primitives = primitives.map { |primitive| primitive.dup.tap { |copy| copy.normals = copy.positions.map { Riggle::Vec3.new(x: 0, y: 0, z: 3 * side) } } }
          color = pixel(draw(primitives, turn: turn, tilt: tilt, linear_colors: false))
          expect(color).to eq([*[(255 * shade(seen)).round] * 3, 255])
        end
      end
    end
    # A surface without an area is as bright as it can be, and a dark side is not black.
    empty = square.first.dup.tap { |primitive| primitive.normals = [Riggle::Vec3.new(x: 0, y: 0, z: 0)] * 4 }
    away = square.first.dup.tap { |primitive| primitive.normals = [Riggle::Vec3.new(x: 3, y: -3, z: 0.1)] * 4 }
    expect([empty, away].map { |primitive| pixel(draw([primitive])).first }).to eq([255, 89])
    expect(square.first.normals).to be_nil
  end

  it "adds the normals that a model does not have as the caller wants them" do
    roof = Riggle.mesh([[-1, 0, 0], [-1, 1, 0], [0, 0, 1], [0, 1, 1], [1, 0, 0], [1, 1, 0]], [[0, 2, 3, 1], [2, 4, 5, 3]]).world_primitives
    flat, smooth = %i[flat smooth].map { |normals| Riggle::Preview.shade(roof, normals).first.normals.map { |normal| normal.to_a.map { |value| value.round(6) } }.uniq }
    slant = Math.sqrt(0.5).round(6)
    expect(flat).to contain_exactly([-slant, 0, slant], [slant, 0, slant])
    # One end of the ridge has two triangles on its left and one on its right, and the other end the opposite.
    expect(smooth).to contain_exactly([-slant, 0, slant], [slant, 0, slant], *[-1, 1].map { |x| [(x / Math.sqrt(10)).round(6), 0, (3 / Math.sqrt(10)).round(6)] })
    dots = Riggle::Primitive.new(positions: roof.first.positions, mode: :points)
    given = roof.first.dup.tap { |primitive| primitive.normals = [Riggle::Vec3.new(x: 1, y: 0, z: 0)] * 6 }
    expect(Riggle::Preview.shade([dots, given], :smooth)).to match([equal(dots), equal(given)])
    expect(roof.first.normals).to be_nil
    # A smooth roof is as bright at its ridge as a surface that faces the viewer.
    expect(pixel(draw(roof, normals: :smooth, linear_colors: false)).first).to be_within(3).of(255 * shade([0, 0, 1]))
    expect(pixel(draw(roof, normals: :flat, linear_colors: false), 6).first).to eq((255 * shade([-Math.sqrt(0.5), 0, Math.sqrt(0.5)])).round)
  end

  it "mixes the colors of a material, its texture, and the vertices" do
    base = [0.5, 0.25, 1.5, 1]
    curve = ->(value) { value**(1 / 2.2) }
    paint = [200, 100, 50, 255]
    colors = [[0.8, 0.5, 0.25]] * 4
    uvs = [[0, 1], [1, 1], [1, 0], [0, 0]]
    look = ->(options, **settings) { pixel(draw(square(**options), **settings)) }
    byte = ->(*values) { [*values.map { |value| (value * 255).round }, 255] }

    expect(look.call({ material: material(base_color_factor: base) })).to eq(byte.call(curve.call(0.5), curve.call(0.25), 1))
    expect(look.call({ material: material(base_color_factor: base) }, linear_colors: false)).to eq(byte.call(0.5, 0.25, 1))
    expect(look.call({ material: material, colors: colors })).to eq(byte.call(curve.call(0.8), curve.call(0.5), curve.call(0.25)))
    expect(look.call({ material: material, colors: colors }, linear_colors: false)).to eq(byte.call(0.8, 0.5, 0.25))
    # The numbers of an image are not linear.
    expect(look.call({ material: material(base_color_texture: picture_of([paint])), uvs: uvs })).to eq(paint)
    expect(look.call({ material: material(base_color_texture: picture_of([paint])) })).to eq([255] * 4)
    all = { material: material(base_color_factor: base, base_color_texture: picture_of([paint])), uvs: uvs, colors: colors }
    expect(look.call(all, linear_colors: false)).to eq(byte.call(0.5 * 200 / 255 * 0.8, 0.25 * 100 / 255 * 0.5, 50 / 255.0 * 0.25))
    expect(look.call({ material: Riggle::Material.new(unlit: true) })).to eq([255] * 4)
    expect(look.call({ material: Riggle::Material.new(base_color_factor: [1, 0, 0], unlit: true) })).to eq([255, 0, 0, 255])

    # The first row of an image is at the top.
    quarters = picture_of([[255, 0, 0, 255], [0, 255, 0, 255]], [[0, 0, 255, 255], [255, 255, 255, 255]])
    picture = draw(square(material: material(base_color_texture: quarters), uvs: uvs))
    expect([[7, 7], [19, 7], [7, 19], [19, 19]].map { |x, y| pixel(picture, x, y).map { |value| value / 200 } }).to eq([[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1], [1, 1, 1, 1]])
  end

  it "lets a glow outshine the light" do
    uvs = [[0, 0], [1, 0], [1, 1], [0, 1]]
    lamp = { material: Riggle::Material.new(base_color_factor: [0.5, 0.5, 0.5, 1], emissive: [0.25, 3, 0]), uvs: uvs }
    plain = pixel(draw(square(material: Riggle::Material.new(base_color_factor: [0.5, 0.5, 0.5, 1])), linear_colors: false)).first
    expect(pixel(draw(square(**lamp), linear_colors: false))).to eq([plain, 255, plain, 255])
    expect(pixel(draw(square(**lamp, material: material(base_color_factor: [0, 0, 0, 1], emissive: [0.25, 3, 0]))))).to eq([(255 * 0.25**(1 / 2.2)).round, 255, 0, 255])
    # A texture weakens the glow.
    glow = material(base_color_factor: [0, 0, 0, 1], emissive: [0.5, 1, 1], emissive_texture: picture_of([[100, 200, 50, 255]]))
    expect(pixel(draw(square(material: glow, uvs: uvs), linear_colors: false))).to eq([50, 200, 50, 255])
    expect(pixel(draw(square(material: glow), linear_colors: false))).to eq([128, 255, 255, 255])
    glow.emissive = [0, 0, 0]
    expect(pixel(draw(square(material: glow, uvs: uvs)))).to eq([0, 0, 0, 255])
  end

  it "shows what is behind a translucent surface, from any side" do
    red, blue = [[1, 0, 0, 0.5], [0, 0, 1, 0.5]].map { |color| material(base_color_factor: color) }
    wall = square(depth: -3, size: 2, material: material(base_color_factor: [0, 1, 0, 1]))
    near, far = square(depth: 1, material: red), square(depth: 0, material: blue)
    [near + far + wall, wall + far + near, far + near + wall].each do |parts|
      # Half of the red, half of the rest from the blue, and what is left of the green.
      expect(pixel(draw(parts))).to eq([128, 64, 64, 255])
      expect(pixel(draw(parts.reject { |part| wall.include?(part) }))).to match([be_within(1).of(170), 0, be_within(1).of(85), be_within(1).of(191)])
      expect(pixel(draw(parts.reject { |part| wall.include?(part) }, turn: 180))).to match([be_within(1).of(85), 0, be_within(1).of(170), be_within(1).of(191)])
    end
    expect(pixel(draw(near, background: "#00ff00"))).to eq([128, 128, 0, 255])
    # Only the kind that a glTF file names counts, and an OBJ file with an opacity of 0 is solid.
    { [0.5, nil] => 128, [0.5, "BLEND"] => 128, [0, "BLEND"] => 0, [0.5, "OPAQUE"] => 255, [0, nil] => 255, [1, nil] => 255, [1, "BLEND"] => 255 }.each do |(alpha, mode), seen|
      expect(pixel(draw(square(material: material(base_color_factor: [1, 1, 1, alpha], alpha_mode: mode)))).last).to eq(seen)
    end
    # The opacity of a vertex and of a texture count too.
    faint = material(alpha_mode: "BLEND", base_color_texture: picture_of([[255, 255, 255, 51]]))
    expect(pixel(draw(square(material: faint, uvs: [[0, 0]] * 4))).last).to eq(51)
    expect(pixel(draw(square(material: material(alpha_mode: "BLEND"), colors: [[1, 1, 1, 0.4]] * 4))).last).to eq(102)
  end

  it "cuts holes into masked surfaces" do
    { [0.4, nil] => 0, [0.6, nil] => 255, [0.6, 0.7] => 0, [0.4, 0.3] => 255, [0.5, 0.5] => 255 }.each do |(alpha, cutoff), seen|
      leaf = material(base_color_factor: [1, 1, 1, alpha], alpha_mode: "MASK", alpha_cutoff: cutoff)
      expect(pixel(draw(square(material: leaf))).last).to eq(seen)
    end
  end

  it "draws lines and points in their colors without light" do
    corners = [[-1, 0, 0], [1, 0, 0], [0, 1, 0], [0, -1, 0]].map { |x, y, z| Riggle::Vec3.new(x: x, y: y, z: z) }
    ink = Riggle::Material.new(base_color_factor: [1, 0, 0, 1])
    lines = Riggle::Primitive.new(positions: corners, indices: [0, 1], mode: :lines, material: ink)
    frame = Riggle::Primitive.new(positions: corners, mode: :points, material: ink)
    picture = draw([lines, frame])
    expect(pixel(picture)).to eq([255, 0, 0, 255])
    expect(pixel(picture, 13, 6).last).to eq(0)
    # A point is as large as two pixels of the picture.
    [1, 2, 3].each do |smoothing|
      dots = draw([frame], smoothing: smoothing).each_packed_pixel.sum { |value| (value >> 24) / 255.0 }
      expect(dots).to be_within(4.1).of(16)
    end
  end

  it "draws the edges of triangles over them, but not through them" do
    skip "needs rbgl 1.5.0" unless RBGL::Engine::Pipeline.method_defined?(:depth_bias=)

    ink = "#ff0000"
    picture = draw(square(material: material), edges: ink)
    # The diagonal goes from the lower left to the upper right corner.
    red = ->(row) { (3..23).select { |x| pixel(picture, x, row) == [255, 0, 0, 255] } }
    expect([6, 13, 20].map(&red)).to match([[be_within(1).of(20)], [be_within(1).of(13)], [be_within(1).of(6)]])
    expect(pixel(picture, 13, 8)).to eq([255] * 4)
    expect(draw(square(material: material), edges: ink, turn: 180).each_packed_pixel.count(0xffff0000)).to be_within(4).of(picture.each_packed_pixel.count(0xffff0000))
    covered = square(material: material) + square(depth: -1, size: 0.5)
    expect(pixel(draw(covered, edges: ink), 13, 8)).to eq([255] * 4)
    expect(draw(covered, edges: ink).each_packed_pixel.count(0xffff0000)).to be_within(4).of(picture.each_packed_pixel.count(0xffff0000))
    dots = Riggle::Primitive.new(positions: square.first.positions, mode: :points, material: material)
    expect(draw([dots], edges: ink).each_packed_pixel.count(0xffff0000)).to eq(0)
  end

  it "smooths the outline of a model" do
    tilted = Riggle.mesh([[0, 0, 0], [3, 1, 0], [2, 4, 0], [-1, 3, 0]], [[0, 1, 2, 3]], material: material).world_primitives
    levels = ->(**options) { Riggle::Preview.render(tilted, width: 27, height: 27, turn: 0, tilt: 0, **options).each_packed_pixel.map { |value| value >> 24 }.uniq.sort }
    expect(levels.call(smoothing: 1)).to eq([0, 255])
    expect(levels.call - [0, 64, 128, 191, 255]).to be_empty
    expect(levels.call.length).to be > 3
    expect(levels.call(smoothing: 3).length).to be_between(6, 10)
    picture = Riggle::Preview.render([Riggle::Primitive.new(positions: tilted.first.positions, mode: :points)])
    expect([picture.width, picture.height]).to eq([640, 480])
    default = Riggle::Preview.render(tilted, width: 27, height: 27)
    expect(default.to_rgba_bytes).to eq(Riggle::Preview.render(tilted, width: 27, height: 27, turn: 30, tilt: 20, smoothing: 2, up: :y, zoom: 1).to_rgba_bytes)
  end

  it "reads the textures from their files, no larger than a picture needs" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "red.png")
      Tessel::Image.new(2, 2, fill: "#ff0000").write(path)
      large = File.join(directory, "red.jpg")
      Tessel::Image.new(64, 64, fill: "#ff0000").write(large)
      uvs = [[0, 0]] * 4
      painted = ->(file) { square(material: material(base_color_texture: Riggle::TextureRef.new(path: file)), uvs: uvs) }

      expect(pixel(draw(painted.call(path)))).to eq([255, 0, 0, 255])
      textures = Riggle::Preview.load_textures(painted.call(large) + square(material: material(base_color_texture: Riggle::TextureRef.new(path: "unused.png"))), 20)
      expect(textures.values.map(&:width)).to eq([32])

      # A missing texture is named once, and the model keeps its color.
      twice = painted.call(File.join(directory, "lost.png")) * 2
      expect { expect(pixel(draw(twice))).to eq([255] * 4) }.to output("Riggle: drew without a texture that is missing or has an unknown format: #{File.join(directory, "lost.png")}\n").to_stderr
      nameless = square(material: material(emissive_texture: Riggle::TextureRef.new), uvs: uvs)
      expect { Riggle::Preview.load_textures(nameless, 9) }.to output(/unknown format: in the model$/).to_stderr
      File.write(path, "nothing")
      expect { draw(painted.call(path)) }.to output(/\ARiggle: drew without a texture: #{Regexp.escape(path)}: ./).to_stderr
    end
  end

  it "says when there is nothing to draw" do
    expect { draw([Riggle::Primitive.new(positions: [], indices: []), Riggle::Primitive.new(positions: [])]) }.to raise_error(ArgumentError, "the model has nothing to draw")
    # A single point has no size, and is still in the picture.
    dot = Riggle::Primitive.new(positions: [Riggle::Vec3.new(x: 7, y: 8, z: 9)], mode: :points)
    expect(pixel(draw([dot] + [Riggle::Primitive.new(positions: [], indices: [])]))).to eq([255] * 4)
    expect(Riggle::Preview.around([dot.bounds, square.first]).to_a.map(&:to_a)).to eq([[-1, -1, 0], [7, 8, 9]])
  end
end
