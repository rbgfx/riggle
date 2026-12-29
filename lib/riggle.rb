# frozen_string_literal: true

require "json"

require_relative "riggle/version"

module Riggle
  class Error < StandardError
    # These errors are kinds of ArgumentError, and `rescue Error` catches them too.
    def self.===(error) = super || (equal?(Error) && UnsupportedError === error)
  end
  class UnsupportedError < ArgumentError; end

  # The new of a Struct with keyword_init builds a hash, which takes three times as long. Models have
  # many vertices, so these types assign the values themselves.
  Vec2 = Struct.new(:x, :y, keyword_init: true) do
    singleton_class.remove_method(:new)
    def self.new(x: nil, y: nil)
      vector = allocate
      vector.x = x
      vector.y = y
      vector
    end

    def to_a = [x, y]
  end
  Vec3 = Struct.new(:x, :y, :z, keyword_init: true) do
    singleton_class.remove_method(:new)
    def self.new(x: nil, y: nil, z: nil)
      vector = allocate
      vector.x = x
      vector.y = y
      vector.z = z
      vector
    end

    def to_a = [x, y, z]
    def +(other) = Vec3.new(x: x + other.x, y: y + other.y, z: z + other.z)
    def -(other) = Vec3.new(x: x - other.x, y: y - other.y, z: z - other.z)
    def *(scalar) = Vec3.new(x: x * scalar, y: y * scalar, z: z * scalar)
    def dot(other) = x * other.x + y * other.y + z * other.z
    def cross(other) = Vec3.new(x: y * other.z - z * other.y, y: z * other.x - x * other.z, z: x * other.y - y * other.x)
    def normalize
      length = Math.sqrt(dot(self))
      length.zero? ? self : self * (1.0 / length)
    end
  end
  Color = Struct.new(:r, :g, :b, :a, keyword_init: true) do
    singleton_class.remove_method(:new)
    def self.new(r: nil, g: nil, b: nil, a: nil)
      color = allocate
      color.r = r
      color.g = g
      color.b = b
      color.a = a
      color
    end

    def to_a = [r, g, b, a]
  end
  Quat = Struct.new(:x, :y, :z, :w, keyword_init: true) do
    def to_a = [x, y, z, w]
    def normalize
      length = Math.sqrt(x * x + y * y + z * z + w * w)
      length.zero? ? self : Quat.new(x: x / length, y: y / length, z: z / length, w: w / length)
    end

    def self.slerp(first, second, amount)
      left = first.normalize
      right = second.normalize
      dot = left.to_a.zip(right.to_a).sum { |a, b| a * b }
      if dot.negative?
        right = new(x: -right.x, y: -right.y, z: -right.z, w: -right.w)
        dot = -dot
      end
      if dot > 0.9995
        return new(
          x: left.x + (right.x - left.x) * amount,
          y: left.y + (right.y - left.y) * amount,
          z: left.z + (right.z - left.z) * amount,
          w: left.w + (right.w - left.w) * amount
        ).normalize
      end

      angle = Math.acos(dot.clamp(-1.0, 1.0))
      scale = Math.sin((1.0 - amount) * angle) / Math.sin(angle)
      other_scale = Math.sin(amount * angle) / Math.sin(angle)
      new(
        x: left.x * scale + right.x * other_scale,
        y: left.y * scale + right.y * other_scale,
        z: left.z * scale + right.z * other_scale,
        w: left.w * scale + right.w * other_scale
      )
    end
  end

  class Mat4
    attr_reader :values

    def initialize(values = nil)
      @values = (values || identity_values).map(&:to_f)
      raise ArgumentError, "Mat4 needs 16 values" unless @values.length == 16
    end

    def [](row, column)
      @values[row * 4 + column]
    end

    def *(other)
      Mat4.new(Array.new(16) { |index| row = index / 4; column = index % 4; (0...4).sum { |k| self[row, k] * other[k, column] } })
    end

    def transform(point)
      x, y, z = point.x, point.y, point.z
      m = @values
      # Array#sum compensates rounding, which plain addition would not.
      w = [m[12] * x, m[13] * y, m[14] * z, m[15]].sum
      Vec3.new(
        x: [m[0] * x, m[1] * y, m[2] * z, m[3]].sum / w,
        y: [m[4] * x, m[5] * y, m[6] * z, m[7]].sum / w,
        z: [m[8] * x, m[9] * y, m[10] * z, m[11]].sum / w
      )
    end

    def self.trs(translation, rotation, scale)
      x, y, z, w = rotation.to_a
      sx, sy, sz = scale.to_a
      Mat4.new([
        (1 - 2 * (y * y + z * z)) * sx, (2 * (x * y - z * w)) * sy, (2 * (x * z + y * w)) * sz, translation.x,
        (2 * (x * y + z * w)) * sx, (1 - 2 * (x * x + z * z)) * sy, (2 * (y * z - x * w)) * sz, translation.y,
        (2 * (x * z - y * w)) * sx, (2 * (y * z + x * w)) * sy, (1 - 2 * (x * x + y * y)) * sz, translation.z,
        0, 0, 0, 1
      ])
    end

    def self.identity = new

    private

    def identity_values = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
  end

  Bounds = Struct.new(:min, :max, keyword_init: true) do
    def self.around(points)
      return if points.empty?

      axes = [points.map(&:x), points.map(&:y), points.map(&:z)].map(&:minmax)
      min, max = axes.transpose.map { |x, y, z| Vec3.new(x: x, y: y, z: z) }
      new(min: min, max: max)
    end

    def center = (min + max) * 0.5

    # The radius of the sphere around #center that contains the box.
    def radius
      half = (max - min) * 0.5
      Math.sqrt(half.dot(half))
    end
  end

  Material = Struct.new(:name, :base_color_factor, :base_color_texture, :emissive, :alpha_mode, :metallic, :roughness, :metallic_roughness_texture, :emissive_texture, :alpha_cutoff, :double_sided, :unlit, :transmission, :ior, :normal_texture, :normal_scale, keyword_init: true)
  # An image that is decoded when it is first asked for.
  class EncodedImage
    attr_reader :bytes

    def initialize(bytes, name) = (@bytes, @name = bytes, name)

    def decode
      require "tessel"
      Riggle.decode_image(@bytes, nil)
    rescue Tessel::UnsupportedError
      warn "Riggle: skipped an image that Tessel cannot decode: #{@name}"
    end

    def inspect = "#<#{self.class} #{@name}>"
  end
  private_constant :EncodedImage

  TextureRef = Struct.new(:path, :image, keyword_init: true) do
    remove_method :image
    def image
      self.image = self[:image].decode if self[:image].is_a?(EncodedImage)
      self[:image]
    end

    # Returns the file of an image that is not decoded yet.
    def encoded = self[:image].is_a?(EncodedImage) ? self[:image].bytes : nil
  end
  MorphTarget = Struct.new(:positions, :normals, keyword_init: true)
  Primitive = Struct.new(:positions, :normals, :uvs, :colors, :indices, :material, :joints, :weights, :targets, :mode, keyword_init: true) do
    remove_method :mode
    def mode = self[:mode] || :triangles

    # The default output would hold every vertex.
    def inspect
      parts = %i[normals uvs colors joints targets].select { |name| self[name] }
      "#<#{self.class} #{mode} positions=#{positions&.length.to_i} indices=#{indices&.length.to_i}#{" with #{parts.join(", ")}" if parts.any?}>"
    end
    alias_method :to_s, :inspect

    # Structs ignore inspect here, which IRB calls.
    def pretty_print(printer) = printer.text(inspect)

    def morph(weights)
      return self unless targets && weights
      raise ArgumentError, "morph weights do not match targets" unless weights.length == targets.length

      dup.tap do |morphed|
        morphed.positions = blend_targets(positions, targets.map(&:positions), weights)
        morphed.normals = blend_targets(normals, targets.map(&:normals), weights).map(&:normalize) if normals
      end
    end

    # Ignores vertices that no index refers to, because glTF primitives can share vertex data.
    def bounds
      Bounds.around(indices ? indices.uniq.map { |index| positions[index] } : positions)
    end

    def to_rbgl(**options)
      require_relative "riggle/rbgl"
      Riggle::RBGL.to_rbgl(self, **options)
    end

    private

    def blend_targets(values, offsets, weights)
      active = offsets.zip(weights).reject { |offset, weight| offset.nil? || weight.zero? }
      values.each_with_index.map { |value, index| active.reduce(value) { |sum, (offset, weight)| sum + offset[index] * weight } }
    end
  end
  Mesh = Struct.new(:name, :primitives, :weights, keyword_init: true)
  # A hidden node hides its descendants too, but no cameras.
  Node = Struct.new(:name, :children, :mesh, :translation, :rotation, :scale, :matrix, :skin, :weights, :camera, :light, :hidden, keyword_init: true)
  # Looks along the negative Z axis of its matrix. Orthographic cameras have a width and height
  # instead of a fov, which is the vertical angle in radians.
  Camera = Struct.new(:name, :type, :fov, :width, :height, :aspect, :near, :far, :matrix, keyword_init: true) do
    def position = matrix.transform(Vec3.new(x: 0, y: 0, z: 0))
    def target = matrix.transform(Vec3.new(x: 0, y: 0, z: -1))
    def up = (matrix.transform(Vec3.new(x: 0, y: 1, z: 0)) - position).normalize
  end
  # Shines along the negative Z axis of its matrix, or in every direction for :point.
  # The angles of a :spot are measured from its axis, in radians.
  Light = Struct.new(:name, :type, :color, :intensity, :range, :inner_angle, :outer_angle, :matrix, keyword_init: true) do
    def position = matrix.transform(Vec3.new(x: 0, y: 0, z: 0))
    def direction = (matrix.transform(Vec3.new(x: 0, y: 0, z: -1)) - position).normalize
  end
  SubScene = Struct.new(:name, :nodes, keyword_init: true)
  Skin = Struct.new(:joints, :inverse_bind_matrices, :skeleton, keyword_init: true)

  class Channel
    attr_reader :node_index, :path, :times, :values, :interpolation

    def initialize(node_index:, path:, times:, values:, interpolation: "LINEAR")
      @node_index, @path, @times, @values, @interpolation = node_index, path.to_sym, times, values, interpolation
    end

    # The default output would hold every key.
    def inspect = "#<#{self.class} #{path} node=#{node_index.inspect} keys=#{times.length}>"

    def sample(time, loop: false)
      return value_at(0) if @times.empty?
      duration = @times.last
      time %= duration if loop && duration.positive?
      return value_at(0) if time <= @times.first
      return value_at(@times.length - 1) if time >= @times.last
      index = @times.bsearch_index { |candidate| candidate > time } - 1
      span = @times[index + 1] - @times[index]
      amount = span.zero? ? 0.0 : (time - @times[index]) / span
      return value_at(index) if @interpolation == "STEP"
      raise UnsupportedError, "unsupported interpolation: #{@interpolation}" unless %w[LINEAR CUBICSPLINE].include?(@interpolation)
      interpolate(value_at(index), value_at(index + 1), amount, index: index, span: span)
    end

    private

    def value_at(index)
      @interpolation == "CUBICSPLINE" ? @values[index * 3 + 1] : @values[index]
    end

    def interpolate(first, second, amount, index:, span:)
      if @interpolation == "CUBICSPLINE"
        outgoing = @values[index * 3 + 2]
        incoming = @values[(index + 1) * 3]
        t2 = amount * amount
        t3 = t2 * amount
        result = first.zip(second, outgoing, incoming).map do |left, right, out, incoming_value|
          (2 * t3 - 3 * t2 + 1) * left + (t3 - 2 * t2 + amount) * out * span + (-2 * t3 + 3 * t2) * right + (t3 - t2) * incoming_value * span
        end
        return normalize_rotation(result) if @path == :rotation && result.length == 4
        return result
      end
      if @path == :rotation && first.length == 4
        return Quat.slerp(
          Quat.new(x: first[0], y: first[1], z: first[2], w: first[3]),
          Quat.new(x: second[0], y: second[1], z: second[2], w: second[3]),
          amount
        ).to_a
      end
      first.zip(second).map { |left, right| left + (right - left) * amount }
    end

    def normalize_rotation(value)
      length = Math.sqrt(value.sum { |component| component * component })
      length.zero? ? value : value.map { |component| component / length }
    end
  end

  class Animation
    attr_reader :name, :channels, :duration

    def initialize(name:, channels:)
      @name, @channels = name, channels
      @duration = channels.flat_map(&:times).max.to_f
    end

    def sample(time, loop: false)
      time %= @duration if loop && @duration.positive?
      @channels.each_with_object({}) do |channel, pose|
        (pose[channel.node_index] ||= {})[channel.path] = channel.sample(time)
      end
    end
  end

  module Skinning
    FIRST_JOINT = [0].freeze
    FULL_WEIGHT = [1.0].freeze
    private_constant :FIRST_JOINT, :FULL_WEIGHT

    module_function

    def apply(primitive, skin, scene, method: :lbs)
      raise ArgumentError, "unknown skinning method: #{method}; use :lbs or :dqs" unless %i[lbs dqs].include?(method.to_sym)
      return primitive.positions.dup unless skin
      matrices = joint_matrices(primitive, skin, scene)
      return apply_dual_quaternions(primitive, matrices) if method.to_sym == :dqs && matrices.all? { |matrix| rigid_transform?(matrix) }
      return apply_linear_blend(primitive, matrices)
    end

    def apply_normals(primitive, skin, scene, method: :lbs)
      raise ArgumentError, "unknown skinning method: #{method}; use :lbs or :dqs" unless %i[lbs dqs].include?(method.to_sym)
      return nil unless primitive.normals
      return primitive.normals.map(&:dup) unless skin

      matrices = joint_matrices(primitive, skin, scene)
      if method.to_sym == :dqs && matrices.all? { |matrix| rigid_transform?(matrix) }
        return apply_dual_quaternion_normals(primitive, matrices)
      end
      apply_linear_blend_normals(primitive, matrices)
    end

    # Moves a primitive with one matrix per joint, or with the first one when it has no joints.
    def deform(primitive, matrices)
      check_joints(primitive, matrices.length)
      primitive.dup.tap do |deformed|
        deformed.positions = apply_linear_blend(primitive, matrices)
        deformed.normals = apply_linear_blend_normals(primitive, matrices) if primitive.normals
        deformed.joints = deformed.weights = deformed.targets = nil
      end
    end

    def joint_matrices(primitive, skin, scene)
      check_joints(primitive, skin.joints.length)
      skin_matrices(skin, scene)
    end
    private_class_method :joint_matrices

    def check_joints(primitive, count)
      primitive.joints&.each do |indices|
        indices.each do |index|
          raise ArgumentError, "invalid skin joint index: #{index}" unless index.is_a?(Integer) && index >= 0 && index < count
        end
      end
    end
    private_class_method :check_joints

    def skin_matrices(skin, scene, world = scene.world_matrices)
      skin.joints.map.with_index do |joint, index|
        matrix = joint.is_a?(Integer) && joint >= 0 && world[joint] || scene.world_matrix(joint)
        matrix * (skin.inverse_bind_matrices&.[](index) || Mat4.identity)
      end
    end

    def apply_linear_blend(primitive, matrices)
      rows = matrices.map(&:values)
      affine = rows.all? { |row| row.last(4) == [0.0, 0.0, 0.0, 1.0] }
      all_joints, all_weights = primitive.joints, primitive.weights
      primitive.positions.each_with_index.map do |position, index|
        joints = all_joints&.[](index) || FIRST_JOINT
        weights = normalized_weights(all_weights&.[](index) || FULL_WEIGHT)
        px, py, pz = position.x, position.y, position.z
        x = y = z = 0.0
        joints.each_with_index do |joint, weight_index|
          m = rows[joint]
          weight = weights[weight_index] || 0
          next if m.nil? || weight.zero?

          # Array#sum compensates rounding, which plain addition would not.
          w = affine ? 1.0 : [m[12] * px, m[13] * py, m[14] * pz, m[15]].sum
          x += [m[0] * px, m[1] * py, m[2] * pz, m[3]].sum / w * weight
          y += [m[4] * px, m[5] * py, m[6] * pz, m[7]].sum / w * weight
          z += [m[8] * px, m[9] * py, m[10] * pz, m[11]].sum / w * weight
        end
        Vec3.new(x: x, y: y, z: z)
      end
    end
    private_class_method :apply_linear_blend

    def apply_linear_blend_normals(primitive, matrices)
      rows = matrices.map { |matrix| normal_matrix(matrix) }
      all_joints, all_weights = primitive.joints, primitive.weights
      primitive.normals.each_with_index.map do |normal, index|
        joints = all_joints&.[](index) || FIRST_JOINT
        weights = all_weights&.[](index) || FULL_WEIGHT
        raise ArgumentError, "skin weights do not match joints" if joints.length != weights.length
        weights = normalized_weights(weights)
        nx, ny, nz = normal.x, normal.y, normal.z
        x = y = z = 0.0
        joints.each_with_index do |joint, weight_index|
          m = rows[joint]
          weight = weights[weight_index]
          next if m.nil? || weight.zero?

          x += (m[0] * nx + m[1] * ny + m[2] * nz) * weight
          y += (m[3] * nx + m[4] * ny + m[5] * nz) * weight
          z += (m[6] * nx + m[7] * ny + m[8] * nz) * weight
        end
        Vec3.new(x: x, y: y, z: z).normalize
      end
    end
    private_class_method :apply_linear_blend_normals

    def normalized_weights(weights)
      total = weights.sum
      total.positive? && total != 1.0 ? weights.map { |weight| weight.fdiv(total) } : weights
    end
    private_class_method :normalized_weights

    # The rows of the inverse transpose, or of the matrix itself when it is singular.
    def normal_matrix(matrix)
      a, b, c = matrix[0, 0], matrix[0, 1], matrix[0, 2]
      d, e, f = matrix[1, 0], matrix[1, 1], matrix[1, 2]
      g, h, i = matrix[2, 0], matrix[2, 1], matrix[2, 2]
      determinant = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
      return [a, b, c, d, e, f, g, h, i] if determinant.abs < 1e-12

      [
        (e * i - f * h) / determinant, (f * g - d * i) / determinant, (d * h - e * g) / determinant,
        (c * h - b * i) / determinant, (a * i - c * g) / determinant, (b * g - a * h) / determinant,
        (b * f - c * e) / determinant, (c * d - a * f) / determinant, (a * e - b * d) / determinant
      ]
    end
    private_class_method :normal_matrix

    def rigid_transform?(matrix)
      basis = [
        [matrix[0, 0], matrix[1, 0], matrix[2, 0]],
        [matrix[0, 1], matrix[1, 1], matrix[2, 1]],
        [matrix[0, 2], matrix[1, 2], matrix[2, 2]]
      ]
      lengths = basis.map { |axis| Math.sqrt(axis.sum { |value| value * value }) }
      return false unless lengths.all? { |length| (length - 1.0).abs < 1e-5 }

      x, y, z = basis.map { |axis| Vec3.new(x: axis[0], y: axis[1], z: axis[2]) }
      return false if x.cross(y).dot(z).negative?

      dot = ->(first, second) { first.zip(second).sum { |left, right| left * right } }
      dot.call(basis[0], basis[1]).abs < 1e-5 && dot.call(basis[0], basis[2]).abs < 1e-5 && dot.call(basis[1], basis[2]).abs < 1e-5
    end
    private_class_method :rigid_transform?

    def apply_dual_quaternions(primitive, matrices)
      dual_quaternions = matrices.map { |matrix| dual_quaternion(matrix) }
      primitive.positions.each_with_index.map do |position, index|
        real, dual = blended_dual_quaternion(primitive, index, dual_quaternions)
        transform_dual_quaternion(position, real, dual)
      end
    end
    private_class_method :apply_dual_quaternions

    def apply_dual_quaternion_normals(primitive, matrices)
      dual_quaternions = matrices.map { |matrix| dual_quaternion(matrix) }
      primitive.normals.each_index.map do |index|
        real, = blended_dual_quaternion(primitive, index, dual_quaternions)
        transform_dual_quaternion_vector(primitive.normals[index], real)
      end
    end
    private_class_method :apply_dual_quaternion_normals

    def blended_dual_quaternion(primitive, index, dual_quaternions)
      joints = primitive.joints&.[](index) || [0]
      weights = primitive.weights&.[](index) || [1.0]
      raise ArgumentError, "skin weights do not match joints" if joints.length != weights.length
      reference = nil
      rx = ry = rz = rw = dx = dy = dz = dw = 0.0
      joints.each_with_index do |joint, weight_index|
        real, dual = dual_quaternions[joint]
        next unless real
        weight = weights[weight_index].to_f
        reference ||= real
        next if weight.zero?

        sign = quaternion_dot(reference, real).negative? ? -1.0 : 1.0
        rx += real[0] * weight * sign
        ry += real[1] * weight * sign
        rz += real[2] * weight * sign
        rw += real[3] * weight * sign
        dx += dual[0] * weight * sign
        dy += dual[1] * weight * sign
        dz += dual[2] * weight * sign
        dw += dual[3] * weight * sign
      end
      [[rx, ry, rz, rw], [dx, dy, dz, dw]]
    end
    private_class_method :blended_dual_quaternion

    def dual_quaternion(matrix)
      trace = matrix[0, 0] + matrix[1, 1] + matrix[2, 2]
      rotation = if trace.positive?
        root = Math.sqrt(trace + 1.0) * 2
        [
          (matrix[2, 1] - matrix[1, 2]) / root,
          (matrix[0, 2] - matrix[2, 0]) / root,
          (matrix[1, 0] - matrix[0, 1]) / root,
          0.25 * root
        ]
      elsif matrix[0, 0] > matrix[1, 1] && matrix[0, 0] > matrix[2, 2]
        root = Math.sqrt(1.0 + matrix[0, 0] - matrix[1, 1] - matrix[2, 2]) * 2
        [0.25 * root, (matrix[0, 1] + matrix[1, 0]) / root, (matrix[0, 2] + matrix[2, 0]) / root, (matrix[2, 1] - matrix[1, 2]) / root]
      elsif matrix[1, 1] > matrix[2, 2]
        root = Math.sqrt(1.0 + matrix[1, 1] - matrix[0, 0] - matrix[2, 2]) * 2
        [(matrix[0, 1] + matrix[1, 0]) / root, 0.25 * root, (matrix[1, 2] + matrix[2, 1]) / root, (matrix[0, 2] - matrix[2, 0]) / root]
      else
        root = Math.sqrt(1.0 + matrix[2, 2] - matrix[0, 0] - matrix[1, 1]) * 2
        [(matrix[0, 2] + matrix[2, 0]) / root, (matrix[1, 2] + matrix[2, 1]) / root, 0.25 * root, (matrix[1, 0] - matrix[0, 1]) / root]
      end
      rotation = quaternion_normalize(rotation)
      translation = [matrix[0, 3], matrix[1, 3], matrix[2, 3], 0.0]
      [rotation, quaternion_scale(quaternion_multiply(translation, rotation), 0.5)]
    end
    private_class_method :dual_quaternion

    def transform_dual_quaternion(point, real, dual)
      length = Math.sqrt(real.sum { |value| value * value })
      return point if length.zero?
      real = quaternion_scale(real, 1.0 / length)
      dual = quaternion_scale(dual, 1.0 / length)
      rotated = quaternion_multiply(quaternion_multiply(real, [point.x, point.y, point.z, 0.0]), quaternion_conjugate(real))
      translation = quaternion_multiply(dual, quaternion_conjugate(real)).first(3).map { |value| value * 2 }
      Vec3.new(x: rotated[0] + translation[0], y: rotated[1] + translation[1], z: rotated[2] + translation[2])
    end
    private_class_method :transform_dual_quaternion

    def transform_dual_quaternion_vector(vector, real)
      real = quaternion_normalize(real)
      rotated = quaternion_multiply(quaternion_multiply(real, [vector.x, vector.y, vector.z, 0.0]), quaternion_conjugate(real))
      Vec3.new(x: rotated[0], y: rotated[1], z: rotated[2]).normalize
    end
    private_class_method :transform_dual_quaternion_vector

    def quaternion_multiply(first, second)
      ax, ay, az, aw = first
      bx, by, bz, bw = second
      [aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz]
    end
    private_class_method :quaternion_multiply

    def quaternion_conjugate(quaternion)
      [-quaternion[0], -quaternion[1], -quaternion[2], quaternion[3]]
    end
    private_class_method :quaternion_conjugate

    def quaternion_scale(quaternion, scale)
      quaternion.map { |value| value * scale }
    end
    private_class_method :quaternion_scale

    def quaternion_normalize(quaternion)
      length = Math.sqrt(quaternion.sum { |value| value * value })
      length.zero? ? [0.0, 0.0, 0.0, 1.0] : quaternion_scale(quaternion, 1.0 / length)
    end
    private_class_method :quaternion_normalize

    def quaternion_dot(first, second)
      [first[0] * second[0], first[1] * second[1], first[2] * second[2], first[3] * second[3]].sum
    end
    private_class_method :quaternion_dot
  end

  # glTF files hold linear colors, which grow with the light. The other formats hold colors as screens show them.
  module ColorSpace
    module_function

    # Converts the colors of primitives, whose space is unknown when `linear` is nil.
    def match(primitives, linear, wanted)
      return primitives if linear.nil? || linear == wanted

      materials = Hash.new { |known, material| known[material] = material && convert(material, wanted) }.compare_by_identity
      primitives.map do |primitive|
        primitive.dup.tap do |copy|
          copy.material = materials[primitive.material]
          copy.colors = primitive.colors&.map { |color| color && Color.new(r: curve(color.r, wanted), g: curve(color.g, wanted), b: curve(color.b, wanted), a: color.a) }
        end
      end
    end

    # Emission stays, because all formats give it as an amount of light, often far above 1.
    def convert(material, wanted)
      material.dup.tap do |copy|
        copy.base_color_factor = material.base_color_factor&.then { |red, green, blue, *alpha| [*[red, green, blue].map { |value| curve(value, wanted) }, *alpha] }
      end
    end
    private_class_method :convert

    # The curve of sRGB, or its inverse.
    def curve(value, linear)
      return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4 if linear

      value <= 0.0031308 ? value * 12.92 : 1.055 * value**(1 / 2.4) - 0.055
    end
    private_class_method :curve
  end

  class Scene
    # The values of a node that a file or a builder leaves open.
    REST = { translation: [0, 0, 0], rotation: [0, 0, 0, 1], scale: [1, 1, 1], weights: nil }.each_value(&:freeze).freeze
    private_constant :REST

    attr_reader :meshes, :nodes, :materials, :animations, :skins, :scenes, :default_scene

    # Whether the colors are linear, as in glTF files, or as screens show them, as in all other files. Unknown when nil.
    attr_reader :linear_colors

    def initialize(meshes: [], nodes: [], materials: [], animations: [], skins: [], scenes: [], default_scene: scenes.first, linear_colors: nil)
      @meshes = meshes
      @nodes = nodes
      @materials = materials
      @animations = animations
      @skins = skins
      @scenes = scenes
      @default_scene = default_scene
      @linear_colors = linear_colors
      @rest = nodes.map { |node| REST.keys.to_h { |path| [path, node[path].dup] } }
    end

    # The default output would hold every vertex.
    def inspect
      "#<#{self.class} meshes=#{meshes.length} nodes=#{nodes.length} materials=#{materials.length} animations=#{animations.length}>"
    end

    def each_mesh(sub_scene = default_scene)
      return enum_for(:each_mesh, sub_scene) unless block_given?

      @meshes.each { |mesh| yield mesh, Mat4.identity, nil } if @nodes.empty?
      each_node(sub_scene) { |node, matrix| yield node.mesh, node.skin ? Mat4.identity : matrix, node if node.mesh }
      self
    end

    # Returns the cameras of a scene where their nodes are placed in the current pose.
    def cameras(sub_scene = default_scene) = placed(:camera, sub_scene, hidden: true)

    # Returns the lights of a scene where their nodes are placed in the current pose.
    def lights(sub_scene = default_scene) = placed(:light, sub_scene)

    def bounds(sub_scene = default_scene)
      skinned = skinned_matrices
      boxes = each_mesh(sub_scene).flat_map do |mesh, matrix, node|
        mesh.primitives.filter_map do |primitive|
          posed = (node ? primitive.morph(node.weights) : primitive).dup
          posed.normals = nil
          next Skinning.deform(posed, skinned[node.skin]).bounds if node&.skin

          posed.positions = posed.positions.map { |position| matrix.transform(position) }
          posed.bounds
        end
      end
      Bounds.around(boxes.flat_map(&:to_a))
    end

    # Returns each primitive morphed, skinned, and moved to world space, in the current pose.
    def world_primitives(sub_scene = default_scene)
      skinned = skinned_matrices
      each_mesh(sub_scene).flat_map do |mesh, matrix, node|
        next mesh.primitives unless node

        mesh.primitives.map do |primitive|
          morphed = primitive.morph(node.weights)
          next Skinning.deform(morphed, skinned[node.skin]) if node.skin

          placed = morphed.dup
          placed.joints = placed.weights = nil
          placed.indices = reverse_faces(placed.indices) if placed.indices && placed.mode == :triangles && mirrored?(matrix)
          Skinning.deform(placed, [matrix])
        end
      end
    end

    # Returns a scene with at most this number of triangles in the current pose, or as few as the shape allows.
    # It keeps the materials, texture coordinates, and colors, but no nodes or animations.
    def simplify(triangles, sub_scene = default_scene)
      Scene.new(meshes: [Mesh.new(primitives: Simplifier.simplify(world_primitives(sub_scene), triangles))], materials: materials, linear_colors: linear_colors)
    end

    # Counts the edges of triangles without a neighbor on the other side, in the current pose. A solid for a 3D printer
    # has none. Points closer together than a millionth of the model count as one, because calculated points rarely
    # meet exactly, and neighbors must face the same side.
    def open_edges(sub_scene = default_scene)
      steps = 1e6 / [bounds(sub_scene)&.radius.to_f, Float::MIN * 1e6].max
      points = {}
      edges = Hash.new(0)
      each_triangle(sub_scene) do |triangle|
        a, b, c = triangle.map { |point| points[[(point.x * steps).round, (point.y * steps).round, (point.z * steps).round]] ||= points.length }
        [[a, b], [b, c], [c, a]].each { |from, to| edges[from < to ? [from, to] : [to, from]] += from <=> to }
      end
      edges.each_value.sum(&:abs)
    end

    # The space inside of a closed model in the current pose, in the unit of the file to the third power.
    def volume(sub_scene = default_scene)
      volume = 0.0
      each_triangle(sub_scene) { |a, b, c| volume += a.dot(b.cross(c)) }
      volume / 6
    end

    def each_triangle(sub_scene)
      world_primitives(sub_scene).each do |primitive|
        next unless primitive.mode == :triangles

        corners = primitive.indices ? primitive.indices.map { |index| primitive.positions[index] } : primitive.positions
        corners.each_slice(3) { |triangle| yield triangle if triangle.length == 3 }
      end
    end
    private :each_triangle

    # Writes the triangles in world space, in the current pose, as a binary STL file.
    def write_stl(path) = STL.write(path, world_primitives)

    # Writes the triangles and points in world space, in the current pose, with their colors as a binary PLY file.
    def write_ply(path) = PLY.write(path, ColorSpace.match(world_primitives, linear_colors, false))

    # Writes the triangles in world space, in the current pose, with their colors as a 3MF file, whose unit is a millimeter.
    def write_3mf(path) = ThreeMF.write(path, ColorSpace.match(world_primitives, linear_colors, false))

    # Writes everything in world space, in the current pose, as an OBJ file beside an MTL file and the images of its materials.
    def write_obj(path) = OBJ.write(path, ColorSpace.match(world_primitives, linear_colors, false))

    # Writes everything in world space, in the current pose, with materials and textures as a GLB file.
    def write_glb(path) = GLB.write(path, ColorSpace.match(world_primitives, linear_colors, true))

    def world_matrix(node)
      if node.is_a?(Integer)
        index = node
        raise ArgumentError, "invalid node index: #{node}" unless index >= 0 && index < @nodes.length
        node = @nodes[index]
      else
        index = @nodes.index { |candidate| candidate.equal?(node) } || @nodes.index(node)
      end
      raise ArgumentError, "node is not part of the scene" unless index
      parent = @nodes.index { |candidate| candidate.children.to_a.include?(index) }
      parent ? world_matrix(parent) * local_matrix(node) : local_matrix(node)
    end

    def world_matrices
      parents = {}
      @nodes.each_with_index { |node, index| node.children.to_a.each { |child| parents[child] ||= index } }
      matrices = Array.new(@nodes.length)
      resolve = lambda do |index|
        matrices[index] ||= begin
          parent = parents[index]
          parent ? resolve.call(parent) * local_matrix(@nodes[index]) : local_matrix(@nodes[index])
        end
      end
      @nodes.each_index { |index| resolve.call(index) }
      matrices
    end

    def apply_pose!(pose)
      pose.each do |index, values|
        raise ArgumentError, "invalid node index: #{index}" unless index.is_a?(Integer) && index >= 0 && index < @nodes.length
        node = @nodes[index]
        values.each do |key, value|
          node[key] = case key.to_sym
          when :translation, :scale then Vec3.new(x: value[0], y: value[1], z: value[2])
          when :rotation then Quat.new(x: value[0], y: value[1], z: value[2], w: value[3]).normalize
          when :weights then value.dup
          else raise ArgumentError, "unsupported animation path: #{key}"
          end
        end
      end
      self
    end

    # Mixes two poses, from the first at weight 0 to the second at weight 1. A value that only
    # one of them has is mixed with the value the node was loaded with.
    def blend_poses(first, second, weight)
      weight = Float(weight)
      raise ArgumentError, "pose weight must not be NaN" if weight.nan?

      weight = weight.clamp(0.0, 1.0)
      (first.keys | second.keys).to_h do |index|
        raise ArgumentError, "invalid node index: #{index}" unless index.is_a?(Integer) && index >= 0 && index < @rest.length

        from, to = first.fetch(index, {}), second.fetch(index, {})
        [index, (from.keys | to.keys).to_h { |path| [path, blend_values(path, from[path], to[path], @rest[index][path], weight)] }]
      end
    end

    # Moves every node back to where it was loaded.
    def reset_pose!
      @rest.zip(@nodes) { |rest, node| rest.each { |path, value| node[path] = value.dup } }
      self
    end

    private

    # Returns the joint matrices of each skin, which are calculated when they are first used.
    def skinned_matrices
      world = nil
      Hash.new { |matrices, index| matrices[index] = Skinning.skin_matrices(@skins[index], self, world ||= world_matrices) }
    end

    # Copies what the attribute of each node holds, with the matrix of the node.
    def placed(attribute, sub_scene, hidden: false)
      items = []
      each_node(sub_scene, hidden: hidden) do |node, matrix|
        item = node[attribute]
        items << item.dup.tap { |copy| copy.matrix = matrix } if item
      end
      items
    end

    def blend_values(path, from, to, rest, weight)
      rest = rest&.to_a || REST[path] || (from || to).map { 0.0 }
      from ||= rest
      to ||= rest
      return Quat.slerp(Quat.new(**%i[x y z w].zip(from).to_h), Quat.new(**%i[x y z w].zip(to).to_h), weight).to_a if path == :rotation

      from.zip(to).map { |left, right| left + (right - left) * weight }
    end

    def each_node(sub_scene, hidden: false)
      matrices = world_matrices
      pending = (sub_scene ? sub_scene.nodes : @nodes.each_index.to_a - @nodes.flat_map { |node| node.children.to_a }).reverse
      until pending.empty?
        index = pending.pop
        next if @nodes[index].hidden && !hidden

        yield @nodes[index], matrices[index]
        pending.concat(@nodes[index].children.to_a.reverse)
      end
    end

    def mirrored?(matrix)
      x, y, z = Array.new(3) { |column| Vec3.new(x: matrix[0, column], y: matrix[1, column], z: matrix[2, column]) }
      x.cross(y).dot(z).negative?
    end

    def reverse_faces(indices) = indices.each_slice(3).flat_map { |first, second, third| [first, third, second] }

    def local_matrix(node)
      node.matrix || Mat4.trs(node.translation || Vec3.new(x: 0, y: 0, z: 0), node.rotation || Quat.new(x: 0, y: 0, z: 0, w: 1), node.scale || Vec3.new(x: 1, y: 1, z: 1))
    end
  end

  module Normals
    module_function

    def check(normals)
      raise ArgumentError, "unknown normals: #{normals.inspect}; use :keep, :smooth, :force_smooth, or :flat" unless [:keep, :smooth, :force_smooth, :flat, nil].include?(normals)
    end

    # Applies the normals: option of a loader to primitives that share a space.
    def shade(primitives, normals)
      return if normals == :keep

      targets = primitives.select { |primitive| primitive.mode == :triangles && !(normals == :smooth && primitive.normals) }
      targets.each { |primitive| primitive.indices ||= (0...primitive.positions.length).to_a }
      raise ArgumentError, "glTF indices do not describe whole triangles" unless targets.all? { |primitive| (primitive.indices.length % 3).zero? }
      case normals
      when :smooth, :force_smooth
        shared = smooth(targets.map { |primitive| [primitive.positions, primitive.positions, primitive.indices.each_slice(3)] })
        targets.each { |primitive| primitive.normals = primitive.positions.map { |position| shared[position] } }
      when :flat then targets.each { |primitive| flat(primitive, primitive.indices.each_slice(3)) }
      end
    end

    # Each part is [positions, keys, faces]. Corners with equal keys share a normal.
    def smooth(parts)
      sums = Hash.new { |hash, key| hash[key] = [0.0, 0.0, 0.0] }
      parts.each do |positions, keys, faces|
        corners = keys.map { |key| sums[key] }
        faces.each do |face|
          x, y, z = face_normal(positions, face)
          face.each do |index|
            sum = corners[index]
            sum[0] += x
            sum[1] += y
            sum[2] += z
          end
        end
      end
      sums.transform_values! { |x, y, z| Vec3.new(x: x, y: y, z: z).normalize }
    end

    def flat(primitive, faces)
      order = primitive.indices
      primitive.normals = faces.flat_map do |face|
        x, y, z = face_normal(primitive.positions, face)
        [Vec3.new(x: x, y: y, z: z).normalize] * face.length
      end
      %i[positions uvs colors joints weights].each do |name|
        values = primitive[name]
        primitive[name] = order.map { |index| values[index] } if values
      end
      primitive.targets = primitive.targets&.map { |target| MorphTarget.new(positions: target.positions && order.map { |index| target.positions[index] }) }
      primitive.indices = (0...order.length).to_a
      primitive
    end

    def face_normal(positions, face)
      first = positions[face[0]]
      ax, ay, az = first.x, first.y, first.z
      x = y = z = 0.0
      corner = 1
      while corner < face.length - 1
        second, third = positions[face[corner]], positions[face[corner + 1]]
        bx, by, bz = second.x - ax, second.y - ay, second.z - az
        cx, cy, cz = third.x - ax, third.y - ay, third.z - az
        x += by * cz - bz * cy
        y += bz * cx - bx * cz
        z += bx * cy - by * cx
        corner += 1
      end
      [x, y, z]
    end
    private_class_method :face_normal
  end
  private_constant :Normals

  module OBJ
    module_function

    def load(path, normals: :keep, triangulate: true, base_dir: File.dirname(path))
      text = Riggle.read_text(path)
      text = text.gsub(/\\\r?\n/, "") if text.include?("\\")
      positions = []
      colors = {}
      uvs = []
      normal_values = []
      # One group for each material, and more for its lines and points.
      groups = Hash.new { |hash, key| hash[key] = { tokens: {}, vertices: {}, positions: [], colors: [], uvs: [], normals: [], indices: [], faces: [] } }
      material_name = "default"
      materials = {}
      read_corners = lambda do |fields, group|
        tokens = group[:tokens]
        fields.map do |token|
          tokens[token] || begin
            key = parse_vertex(token, positions.length, uvs.length, normal_values.length)
            index = group[:vertices][key] ||= begin
              group[:positions] << positions[key[0]]
              group[:colors] << colors[key[0]]
              group[:uvs] << (key[1] && uvs[key[1]])
              group[:normals] << (key[2] && normal_values[key[2]])
              group[:vertices].length
            end
            # A negative index counts from the vertices read so far, so its meaning changes.
            tokens[token] = index unless token.include?("-")
            index
          end
        end
      end
      text.each_line do |line|
        fields = line.split
        case fields.shift
        when "v"
          colors[positions.length] = Color.new(r: fields[3].to_f, g: fields[4].to_f, b: fields[5].to_f, a: 1.0) if fields.length >= 6
          x, y, z = fields[0].to_f, fields[1].to_f, fields[2].to_f
          raise ArgumentError, "OBJ vertices must be finite" unless x.finite? && y.finite? && z.finite?

          positions << Vec3.new(x: x, y: y, z: z)
        when "vt" then uvs << Vec2.new(x: fields[0].to_f, y: 1.0 - fields[1].to_f)
        when "vn" then normal_values << Vec3.new(x: fields[0].to_f, y: fields[1].to_f, z: fields[2].to_f)
        when "usemtl" then material_name = fields.join(" ")
        when "mtllib"
          files = [fields.join(" "), *fields].map { |name| File.expand_path(name, base_dir) }
          files = files.first(1) if File.file?(files.first)
          files.each { |file| materials.merge!(MTL.load(file)) if File.file?(file) }
        when "f"
          raise ArgumentError, "OBJ face needs at least three vertices" if fields.length < 3
          group = groups[material_name]
          face = read_corners.call(fields, group)
          triangles = if triangulate && face.length > 3
            (1...face.length - 1).map { |index| [face[0], face[index], face[index + 1]] }
          else
            [face]
          end
          triangles.each do |triangle|
            group[:faces] << triangle
            group[:indices].concat(triangle)
          end
        when "l"
          group = groups[[material_name, :lines]]
          group[:indices].concat(read_corners.call(fields, group).each_cons(2).to_a.flatten)
        when "p"
          group = groups[[material_name, :points]]
          group[:indices].concat(read_corners.call(fields, group))
        end
      end
      # A file with nothing but vertices is a point cloud.
      groups[["default", :points]].update(positions: positions, colors: positions.each_index.map { |index| colors[index] }, indices: positions.each_index.to_a) if groups.empty? && positions.any?
      smooth = Normals.smooth(groups.values.map { |group| [group[:positions], group[:vertices].keys.map(&:first), group[:faces]] }) if %i[smooth force_smooth].include?(normals)
      primitives = groups.map do |(name, mode), group|
        primitive = Primitive.new(positions: group[:positions], colors: group[:colors].compact.empty? ? nil : group[:colors], uvs: group[:uvs].compact.empty? ? nil : group[:uvs], normals: group[:normals].compact.empty? ? nil : group[:normals], indices: group[:indices], material: materials[name] || Material.new(name: name, base_color_factor: [1, 1, 1, 1]))
        next primitive.tap { |shape| shape.mode = mode } if mode

        primitive.normals = group[:vertices].keys.map { |key| smooth[key[0]] } if (normals == :smooth && primitive.normals.nil?) || normals == :force_smooth
        normals == :flat ? Normals.flat(primitive, group[:faces]) : primitive
      end
      Scene.new(meshes: [Mesh.new(name: File.basename(path), primitives: primitives)], materials: materials.values, linear_colors: false)
    end

    def parse_vertex(token, position_count, uv_count, normal_count)
      values = token.split("/", -1)
      raise ArgumentError, "invalid OBJ vertex: #{token}" unless values.length.between?(1, 3)
      values.map!.with_index do |text, index|
        next nil if text.nil? || text.empty?
        raise ArgumentError, "invalid OBJ vertex: #{token}" unless text.match?(/\A-?\d+\z/)
        value = text.to_i
        count = [position_count, uv_count, normal_count][index]
        # Some programs number texture coordinates and normals that they do not write.
        next nil if index.positive? && count.zero?

        resolved = value.negative? ? count + value : value - 1
        raise ArgumentError, "OBJ index out of range: #{token}" unless resolved.between?(0, count - 1)
        resolved
      end
      raise ArgumentError, "OBJ position index is missing" if values[0].nil?
      [values[0], values[1], values[2]]
    end
    private_class_method :parse_vertex
  end

  module MTL
    module_function

    def load(path)
      current = nil
      result = {}
      Riggle.read_text(path).each_line do |line|
        fields = line.split
        keyword = fields.shift
        if keyword == "newmtl"
          current = Material.new(name: fields.join(" "), base_color_factor: [1, 1, 1, 1])
          result[current.name] = current
        end
        next unless current && fields.any?

        case keyword
        when "Kd" then current.base_color_factor = color(fields) + [current.base_color_factor[3]]
        when "Ke" then current.emissive = color(fields)
        when "d" then current.base_color_factor[3] = fields.last.to_f
        when "Tr" then current.base_color_factor[3] = 1.0 - fields.first.to_f
        when "Pm" then current.metallic = fields.first.to_f
        when "Pr" then current.roughness = fields.first.to_f
        when "map_Kd" then current.base_color_texture = TextureRef.new(path: File.expand_path(texture_name(fields), File.dirname(path)))
        when "map_Ke" then current.emissive_texture = TextureRef.new(path: File.expand_path(texture_name(fields), File.dirname(path)))
        when "norm" then current.normal_texture = TextureRef.new(path: File.expand_path(texture_name(fields), File.dirname(path)))
        end
      end
      result
    end

    # A single number is a gray.
    def color(fields)
      values = fields.first(3).map(&:to_f)
      values.length == 3 ? values : [values.first] * 3
    end
    private_class_method :color

    def texture_name(fields)
      name = fields.dup
      while name.length > 1 && name.first.match?(/\A-[a-z]+\z/i)
        name.shift
        name.shift while name.length > 1 && name.first.match?(/\A(?:[-+]?\d*\.?\d+|on|off)\z/i)
      end
      name.join(" ")
    end
    private_class_method :texture_name
  end

  module GLTF
    module_function

    COMPONENTS = { "SCALAR" => 1, "VEC2" => 2, "VEC3" => 3, "VEC4" => 4, "MAT2" => 4, "MAT3" => 9, "MAT4" => 16 }.freeze
    EXTENSIONS = %w[
      EXT_meshopt_compression KHR_lights_punctual KHR_materials_emissive_strength KHR_materials_ior KHR_materials_pbrSpecularGlossiness KHR_materials_transmission
      KHR_materials_unlit KHR_mesh_quantization KHR_meshopt_compression KHR_node_visibility KHR_texture_transform
    ].freeze
    MODES = %i[points lines lines lines triangles triangles triangles].each_with_index.to_h { |mode, index| [index, mode] }.freeze
    # An accessor without a buffer view holds zeros, so a tiny file could ask for any amount of memory.
    MAX_EMPTY_COUNT = 10_000_000
    IMAGE_TYPES = { /\A\xFF\xD8\xFF/n => "JPEG", /\ARIFF.{4}WEBP/mn => "WebP", /\A\xABKTX/n => "KTX" }.freeze
    FORMATS = { 5120 => "c", 5121 => "C", 5122 => "s<", 5123 => "S<", 5125 => "L<", 5126 => "e" }.freeze

    # With `preview`, a size in pixels, only the textures with colors load, and JPEG images only as large as it needs.
    def load(path, normals: :keep, load_images: true, preview: nil, base_dir: File.dirname(path))
      json, binary = document(path)
      raise UnsupportedError, "glTF 2.x is required" unless json.dig("asset", "version").to_s.match?(/\A2\./)
      unsupported = json.fetch("extensionsRequired", []) - EXTENSIONS
      # Without these extensions, a model has the right shape and simpler materials.
      materials, unsupported = unsupported.partition { |name| name.start_with?("KHR_materials_") }
      raise UnsupportedError, "required glTF extensions are not supported: #{unsupported.join(", ")}" unless unsupported.empty?
      warn "Riggle: #{File.basename(path)}: ignored material extensions: #{materials.join(", ")}" if materials.any?
      reference = lambda do |items, index, kind|
        raise ArgumentError, "invalid glTF #{kind} index" unless index.is_a?(Integer) && index.between?(0, items.length - 1)

        items[index]
      end
      buffers = json.fetch("buffers", []).map.with_index { |buffer, index| buffer_data(buffer, index.zero? ? binary : nil, base_dir) }
      slice = lambda do |view|
        index = view.fetch("buffer")
        raise ArgumentError, "invalid glTF buffer view" unless index.is_a?(Integer) && index.between?(0, buffers.length - 1)

        raw = buffers[index] || missing_buffer(json["buffers"][index])
        offset = view.fetch("byteOffset", 0)
        length = view.fetch("byteLength")
        raise ArgumentError, "invalid glTF buffer view" unless offset.is_a?(Integer) && offset >= 0 && length.is_a?(Integer) && length >= 0 && offset + length <= raw.bytesize
        [raw, offset, length]
      end
      views = json.fetch("bufferViews", []).map do |view|
        packed = Meshopt::NAMES.filter_map { |name| view.dig("extensions", name) }.first
        next view.tap(&slice) unless packed && buffers.fetch(view.fetch("buffer"), true).nil?

        raw, offset, length = slice.call(packed)
        data = Meshopt.decode(raw.byteslice(offset, length), mode: packed["mode"], count: packed["count"], stride: packed["byteStride"], filter: packed.fetch("filter", "NONE"))
        raise ArgumentError, "invalid glTF buffer view" unless data.bytesize == view.fetch("byteLength")

        buffers << data
        view.merge("buffer" => buffers.length - 1, "byteOffset" => 0)
      end
      view_at = ->(index) { reference.call(views, index, "buffer view") }
      accessors = json.fetch("accessors", [])
      access = lambda do |index|
        definition = reference.call(accessors, index, "accessor")
        view = view_at.call(definition["bufferView"]) if definition.key?("bufferView")
        count = definition["count"]
        components = COMPONENTS.fetch(definition["type"]) { |type| raise ArgumentError, "invalid glTF accessor type: #{type.inspect}" }
        format = FORMATS.fetch(definition["componentType"]) { |type| raise ArgumentError, "invalid glTF accessor component type: #{type.inspect}" }
        item_size = format_size(format) * components
        read_values = lambda do |buffer_view, byte_offset, value_count, value_format, value_size, value_components|
          raw = buffers.fetch(buffer_view.fetch("buffer"))
          view_start = buffer_view.fetch("byteOffset", 0)
          view_length = buffer_view.fetch("byteLength")
          raise ArgumentError, "invalid glTF accessor byte offset" unless byte_offset.is_a?(Integer) && byte_offset >= 0
          raise ArgumentError, "invalid glTF accessor count" unless value_count.is_a?(Integer) && value_count >= 0

          start = view_start + byte_offset
          view_end = view_start + view_length
          stride = buffer_view["byteStride"] || value_size
          raise ArgumentError, "invalid glTF accessor stride" unless stride.is_a?(Integer) && stride >= value_size
          needed = value_count.zero? ? 0 : (value_count - 1) * stride + value_size
          raise ArgumentError, "glTF accessor exceeds buffer view" if start + needed > view_end
          if stride == value_size
            values = raw.unpack("#{value_format}#{value_count * value_components}", offset: start)
            next value_components == 1 ? values : values.each_slice(value_components).to_a
          end
          template = "#{value_format}#{value_components}"
          Array.new(value_count) do |item|
            value = raw.unpack(template, offset: start + item * stride)
            value_components == 1 ? value.first : value
          end
        end
        values = if view
          read_values.call(view, definition.fetch("byteOffset", 0), count, format, item_size, components)
        else
          raise ArgumentError, "glTF accessor count is missing" unless count
          raise ArgumentError, "invalid glTF accessor count" unless count.is_a?(Integer) && count.between?(0, MAX_EMPTY_COUNT)

          Array.new(count) { components == 1 ? 0 : Array.new(components, 0) }
        end
        values.map! { |value| normalize(value, definition["componentType"]) } if definition["normalized"]
        sparse = definition["sparse"]
        if sparse
          sparse_count = sparse.fetch("count")
          raise ArgumentError, "sparse accessor count exceeds accessor count" if sparse_count > count
          index_view = view_at.call(sparse.fetch("indices").fetch("bufferView"))
          index_component = sparse.fetch("indices").fetch("componentType")
          index_format = { 5121 => "C", 5123 => "S<", 5125 => "L<" }.fetch(index_component) { raise ArgumentError, "invalid sparse index component type" }
          index_values = read_values.call(index_view, sparse["indices"].fetch("byteOffset", 0), sparse_count, index_format, format_size(index_format), 1)
          value_view = view_at.call(sparse.fetch("values").fetch("bufferView"))
          sparse_values = read_values.call(value_view, sparse["values"].fetch("byteOffset", 0), sparse_count, format, item_size, components)
          index_values.each_with_index do |target, sparse_index|
            raise ArgumentError, "sparse accessor index is out of range" if target >= count
            value = sparse_values[sparse_index]
            value = normalize(value, definition["componentType"]) if definition["normalized"]
            values[target] = value
          end
        end
        values
      end
      undecoded = {}.compare_by_identity
      image_refs = json.fetch("images", []).map.with_index do |image, index|
        uri = image["uri"]
        embedded = uri&.start_with?("data:")
        file = resolve_uri(uri, base_dir, "image") if uri && !embedded
        view = view_at.call(image.fetch("bufferView")) unless uri
        next TextureRef.new(path: file, image: nil) unless load_images

        bytes = if embedded
          raise UnsupportedError, "unsupported glTF image URI" unless uri.match?(/\Adata:[^,]*;base64,/)
          uri.split(",", 2).last.unpack1("m0")
        elsif file
          File.binread(file)
        else
          buffers.fetch(view.fetch("buffer")).byteslice(view.fetch("byteOffset", 0), view.fetch("byteLength"))
        end
        TextureRef.new(path: file, image: nil).tap { |ref| undecoded[ref] = [bytes, file ? uri : image["name"] || "image #{index}"] }
      end
      skipped = []
      # Decodes only the images that a Material holds. Normal maps wait until they are used, because they can take seconds.
      decode = lambda do |ref|
        bytes, name = undecoded.delete(ref)
        next ref unless bytes

        require "tessel"
        begin
          ref.image = Riggle.decode_image(bytes, preview)
        rescue Tessel::UnsupportedError
          type = IMAGE_TYPES.find { |signature, _name| bytes.b.match?(signature) }&.last || "unknown format"
          skipped << "#{name} (#{type})"
        rescue Tessel::DecodeError => error
          raise error.class, "#{name}: #{error.message}"
        end
        ref
      end
      wait = lambda do |ref|
        require "tessel" if undecoded.key?(ref)
        ref.image = EncodedImage.new(*undecoded[ref]) if undecoded.key?(ref)
        ref
      end
      textures = json.fetch("textures", []).map { |texture| texture.key?("source") ? reference.call(image_refs, texture["source"], "image") : nil }
      materials = json.fetch("materials", []).map do |material|
        pbr = metallic_roughness(material)
        texture = ->(mapping, read = decode) { mapping && read.call(reference.call(textures, mapping["index"], "texture")) }
        strength = material.dig("extensions", "KHR_materials_emissive_strength", "emissiveStrength")
        emissive = material["emissiveFactor"] || [0, 0, 0]
        factors = { "baseColorFactor" => [pbr["baseColorFactor"] || [1, 1, 1, 1], 4], "emissiveFactor" => [emissive, 3],
                    "metallicFactor" => [[pbr.fetch("metallicFactor", 1.0)], 1], "roughnessFactor" => [[pbr.fetch("roughnessFactor", 1.0)], 1] }
        factors.each do |name, (values, count)|
          raise ArgumentError, "glTF #{name} must be #{count == 1 ? "a number" : "#{count} numbers"}" unless values.is_a?(Array) && values.length == count && values.all?(Numeric)
        end
        Material.new(
          name: material["name"],
          base_color_factor: pbr["baseColorFactor"] || [1, 1, 1, 1],
          base_color_texture: texture.call(pbr["baseColorTexture"]),
          metallic: pbr.fetch("metallicFactor", 1.0),
          roughness: pbr.fetch("roughnessFactor", 1.0),
          metallic_roughness_texture: preview ? nil : texture.call(pbr["metallicRoughnessTexture"]),
          emissive: strength ? emissive.map { |value| value * strength } : emissive,
          emissive_texture: texture.call(material["emissiveTexture"]),
          alpha_mode: material["alphaMode"] || "OPAQUE",
          alpha_cutoff: material["alphaCutoff"] || 0.5,
          double_sided: material["doubleSided"] || false,
          unlit: material.dig("extensions", "KHR_materials_unlit") ? true : false,
          transmission: material.dig("extensions", "KHR_materials_transmission", "transmissionFactor") || 0.0,
          ior: material.dig("extensions", "KHR_materials_ior", "ior") || 1.5,
          normal_texture: preview ? nil : texture.call(material["normalTexture"], wait),
          normal_scale: material["normalTexture"]&.fetch("scale", 1.0)
        )
      end
      warn "Riggle: #{File.basename(path)}: skipped images that Tessel cannot decode: #{skipped.join(", ")}" if skipped.any?
      meshes = json.fetch("meshes", []).map do |mesh|
        primitives = mesh.fetch("primitives").map do |primitive|
          mode = primitive["mode"] || 4
          topology = MODES.fetch(mode) { raise ArgumentError, "invalid glTF primitive mode: #{mode.inspect}" }
          attributes = primitive.fetch("attributes")
          raise ArgumentError, "glTF primitive has no POSITION attribute" unless attributes["POSITION"]

          position = reference.call(accessors, attributes["POSITION"], "accessor")
          if primitive.dig("extensions", "KHR_draco_mesh_compression") && !position.key?("bufferView")
            raise UnsupportedError, "glTF primitive is only stored with KHR_draco_mesh_compression, which is not supported"
          end

          vertex_count = position["count"]
          attribute = lambda do |name, *types, from: attributes|
            next unless from[name]

            definition = reference.call(accessors, from[name], "accessor")
            raise ArgumentError, "invalid glTF #{name} accessor type: #{definition["type"]}" unless types.include?(definition["type"])
            raise ArgumentError, "glTF #{name} count does not match POSITION" unless definition["count"] == vertex_count

            access.call(from[name])
          end
          vectors = ->(name, from) { attribute.call(name, "VEC3", from: from)&.map { |v| Vec3.new(x: v[0], y: v[1], z: v[2]) } }
          positions = vectors.call("POSITION", attributes)
          raise ArgumentError, "glTF vertices must be finite" unless positions.all? { |point| point.x.finite? && point.y.finite? && point.z.finite? }

          influences = lambda do |name|
            sets = attributes.keys.grep(/\A#{name}_\d+\z/).sort_by { |key| key[/\d+/].to_i }.map { |key| attribute.call(key, "VEC4") }
            sets.length < 2 ? sets.first : sets.transpose.map { |values| values.flatten(1) }
          end
          colors = attribute.call("COLOR_0", "VEC3", "VEC4")&.map { |value| Color.new(r: value[0], g: value[1], b: value[2], a: value.fetch(3, 1.0)) }
          material = reference.call(materials, primitive["material"], "material") if primitive.key?("material")
          mapping = material && metallic_roughness(json["materials"][primitive["material"]])["baseColorTexture"] || {}
          transform = mapping.dig("extensions", "KHR_texture_transform") || {}
          uvs = attribute.call("TEXCOORD_#{transform["texCoord"] || mapping["texCoord"] || 0}", "VEC2")
          indices = primitive["indices"] ? access.call(primitive["indices"]) : (0...positions.length).to_a
          raise ArgumentError, "glTF vertex index is out of range" unless indices.all? { |index| index.is_a?(Integer) && index < positions.length }
          indices = expand(indices, mode)
          Primitive.new(
            positions: positions,
            normals: vectors.call("NORMAL", attributes),
            uvs: uvs && transform_uvs(uvs, transform),
            colors: colors,
            joints: influences.call("JOINTS"),
            weights: influences.call("WEIGHTS"),
            indices: indices,
            mode: topology,
            targets: primitive["targets"]&.map { |target| MorphTarget.new(positions: vectors.call("POSITION", target), normals: vectors.call("NORMAL", target)) },
            material: material
          )
        end
        Normals.shade(primitives, normals)
        Mesh.new(name: mesh["name"], primitives: primitives, weights: mesh["weights"] || primitives.first&.targets&.map { 0.0 })
      end
      node_definitions = json.fetch("nodes", [])
      skin_definitions = json.fetch("skins", [])
      parent_counts = Array.new(node_definitions.length, 0)
      node_definitions.each do |node|
        (node["children"] || []).each do |child|
          reference.call(node_definitions, child, "node")
          parent_counts[child] += 1
          raise ArgumentError, "invalid glTF node hierarchy: multiple parents" if parent_counts[child] > 1
        end
      end
      roots = parent_counts.each_index.select { |index| parent_counts[index].zero? }
      visited = 0
      until roots.empty?
        visited += 1
        (node_definitions[roots.pop]["children"] || []).each do |child|
          parent_counts[child] -= 1
          roots << child if parent_counts[child].zero?
        end
      end
      raise ArgumentError, "invalid glTF node hierarchy: cycle" unless visited == node_definitions.length

      cameras = json.fetch("cameras", []).map { |definition| camera(definition) }
      lights = (json.dig("extensions", "KHR_lights_punctual", "lights") || []).map { |definition| light(definition) }
      nodes = node_definitions.map do |node|
        children = node["children"] || []
        reference.call(skin_definitions, node["skin"], "skin") if node.key?("skin")
        translation = node["translation"] || [0, 0, 0]
        rotation = node["rotation"] || [0, 0, 0, 1]
        scale = node["scale"] || [1, 1, 1]
        matrix = node["matrix"]&.each_slice(4)&.to_a
        mesh = reference.call(meshes, node["mesh"], "mesh") if node.key?("mesh")
        light = node.dig("extensions", "KHR_lights_punctual")&.then { |extension| reference.call(lights, extension["light"], "light") }
        Node.new(name: node["name"], children: children, mesh: mesh, weights: (node["weights"] || mesh&.weights)&.dup, translation: Vec3.new(x: translation[0], y: translation[1], z: translation[2]), rotation: Quat.new(x: rotation[0], y: rotation[1], z: rotation[2], w: rotation[3]), scale: Vec3.new(x: scale[0], y: scale[1], z: scale[2]), matrix: matrix && Mat4.new(matrix.transpose.flatten), skin: node["skin"], camera: node.key?("camera") ? reference.call(cameras, node["camera"], "camera") : nil, light: light, hidden: node.dig("extensions", "KHR_node_visibility", "visible") == false)
      end
      skins = skin_definitions.map do |skin|
        joints = skin.fetch("joints")
        joints.each { |index| reference.call(nodes, index, "node") }
        reference.call(nodes, skin["skeleton"], "node") if skin.key?("skeleton")
        inverse_bind_matrices = if skin["inverseBindMatrices"]
          access.call(skin["inverseBindMatrices"]).map { |value| Mat4.new(value.each_slice(4).to_a.transpose.flatten) }
        end
        Skin.new(joints: joints, inverse_bind_matrices: inverse_bind_matrices, skeleton: skin["skeleton"])
      end
      animations = json.fetch("animations", []).map do |animation|
        samplers = animation.fetch("samplers")
        channels = animation.fetch("channels").filter_map do |channel|
          sampler = reference.call(samplers, channel.fetch("sampler"), "animation sampler")
          target = channel.fetch("target")
          next unless target.key?("node")

          reference.call(nodes, target.fetch("node"), "node")
          interpolation = sampler.fetch("interpolation", "LINEAR")
          times = access.call(sampler.fetch("input"))
          values = access.call(sampler.fetch("output"))
          count = times.length * (interpolation == "CUBICSPLINE" ? 3 : 1)
          values = values.each_slice([values.length / count, 1].max).to_a if target["path"] == "weights" && count.positive?
          raise ArgumentError, "glTF animation output count does not match its input" unless values.length == count

          Channel.new(node_index: target.fetch("node"), path: target.fetch("path"), times: times, values: values, interpolation: interpolation)
        end
        Animation.new(name: animation["name"], channels: channels)
      end
      scenes = json.fetch("scenes", []).map do |scene|
        SubScene.new(name: scene["name"], nodes: scene.fetch("nodes", []).each { |index| reference.call(nodes, index, "node") })
      end
      default_scene = json.key?("scene") ? reference.call(scenes, json["scene"], "scene") : scenes.first
      Scene.new(meshes: meshes, nodes: nodes, materials: materials, animations: animations, skins: skins, scenes: scenes, default_scene: default_scene, linear_colors: true)
    rescue JSON::ParserError => e
      raise ArgumentError, "invalid glTF JSON: #{e.message}"
    rescue KeyError => e
      raise ArgumentError, "invalid glTF: #{e.key} is missing"
    rescue NoMethodError, TypeError => e
      raise ArgumentError, "invalid glTF: a value has the wrong type (#{e.message})"
    end

    def camera(definition)
      type = definition["type"]
      raise ArgumentError, "invalid glTF camera type: #{type.inspect}" unless %w[perspective orthographic].include?(type)

      lens = definition.fetch(type)
      width, height = lens.values_at("xmag", "ymag").map { |half| half && half * 2 }
      Camera.new(name: definition["name"], type: type.to_sym, fov: lens["yfov"], width: width, height: height,
                 aspect: lens["aspectRatio"], near: lens["znear"], far: lens["zfar"], matrix: Mat4.identity)
    end
    private_class_method :camera

    def light(definition)
      type = definition["type"]
      raise ArgumentError, "invalid glTF light type: #{type.inspect}" unless %w[directional point spot].include?(type)

      cone = definition["spot"] || {} if type == "spot"
      Light.new(name: definition["name"], type: type.to_sym, color: definition["color"] || [1.0, 1.0, 1.0], intensity: definition["intensity"] || 1.0,
                range: definition["range"], inner_angle: cone && (cone["innerConeAngle"] || 0.0), outer_angle: cone && (cone["outerConeAngle"] || Math::PI / 4),
                matrix: Mat4.identity)
    end
    private_class_method :light

    # Materials that predate metallicRoughness exports keep their colors in an extension.
    def metallic_roughness(material)
      return material["pbrMetallicRoughness"] if material["pbrMetallicRoughness"]

      glossy = material.dig("extensions", "KHR_materials_pbrSpecularGlossiness")
      return {} unless glossy

      { "baseColorFactor" => glossy["diffuseFactor"], "baseColorTexture" => glossy["diffuseTexture"],
        "metallicFactor" => 0.0, "roughnessFactor" => 1.0 - glossy.fetch("glossinessFactor", 1.0) }
    end
    private_class_method :metallic_roughness

    # Turns counterclockwise, as the extension text and the Khronos sample renderer
    # do. The matrix printed in the extension turns the other way.
    def transform_uvs(uvs, transform)
      return uvs.map { |u, v| Vec2.new(x: u, y: v) } unless transform.key?("offset") || transform.key?("rotation") || transform.key?("scale")

      offset_u, offset_v = transform["offset"] || [0.0, 0.0]
      scale_u, scale_v = transform["scale"] || [1.0, 1.0]
      sine, cosine = Math.sin(transform["rotation"] || 0.0), Math.cos(transform["rotation"] || 0.0)
      uvs.map do |u, v|
        u *= scale_u
        v *= scale_v
        Vec2.new(x: offset_u + cosine * u + sine * v, y: offset_v - sine * u + cosine * v)
      end
    end
    private_class_method :transform_uvs

    # Some exporters write names in another encoding, which must not keep the model from loading.
    def parse_json(bytes) = JSON.parse(bytes.dup.force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF"))
    private_class_method :parse_json

    def document(path)
      bytes = File.binread(path)
      unless bytes.start_with?("glTF")
        raise ArgumentError, "#{File.basename(path)} is not an OBJ, glTF, STL, PLY, or 3MF file" unless bytes.match?(/\A(\xEF\xBB\xBF)?\s*\{/n)

        return [parse_json(bytes), nil]
      end
      raise ArgumentError, "invalid GLB" unless bytes.byteslice(4, 8).unpack("L<2") == [2, bytes.bytesize]
      cursor = 12
      json = nil
      binary = nil
      while cursor < bytes.bytesize
        raise ArgumentError, "truncated GLB chunk" if cursor + 8 > bytes.bytesize
        length, type = bytes.byteslice(cursor, 8).unpack("L<2")
        raise ArgumentError, "truncated GLB chunk" if cursor + 8 + length > bytes.bytesize
        chunk = bytes.byteslice(cursor + 8, length)
        if type == 0x4E4F534A
          json = parse_json(chunk)
        elsif type == 0x004E4942
          binary = chunk
        end
        cursor += 8 + length
      end
      raise ArgumentError, "GLB is missing JSON" unless json
      [json, binary]
    end
    private_class_method :document

    def expand(indices, mode)
      case mode
      when 2 then [*expand(indices, 3), *indices.last, *indices.first]
      when 3 then indices.each_cons(2).to_a.flatten
      when 5 then indices.each_cons(3).with_index.flat_map { |(first, second, third), index| index.even? ? [first, second, third] : [first, third, second] }
      when 6 then indices.drop(1).each_cons(2).flat_map { |second, third| [second, third, indices[0]] }
      else indices
      end
    end
    private_class_method :expand

    def buffer_data(definition, binary, base_dir)
      uri = definition["uri"]
      return unless uri || binary

      data = if uri.nil?
        binary
      elsif uri.start_with?("data:")
        raise UnsupportedError, "unsupported glTF data URI" unless uri.match?(/\Adata:[^,]*;base64,/)
        uri.split(",", 2).last.unpack1("m0")
      else
        File.binread(resolve_uri(uri, base_dir, "buffer"))
      end
      raise ArgumentError, "glTF buffer is truncated" if data.bytesize < definition.fetch("byteLength")
      data
    end
    private_class_method :buffer_data

    # Compressed files may have buffers without data, which only tell the size of the decoded data.
    def missing_buffer(definition)
      compression = definition["extensions"]&.find { |_name, options| options["fallback"] }&.first
      raise ArgumentError, "glTF buffer has no data" if compression.nil? || Meshopt::NAMES.include?(compression)

      raise UnsupportedError, "glTF buffer is only stored with #{compression}, which is not supported"
    end
    private_class_method :missing_buffer

    def resolve_uri(uri, base_dir, kind)
      path = File.expand_path(uri, base_dir)
      unless File.exist?(path)
        decoded = uri.b.gsub(/%\h\h/) { |code| code[1, 2].hex.chr }.force_encoding(Encoding::UTF_8)
        path = File.expand_path(decoded, base_dir)
      end
      inside = path.start_with?(File.expand_path(base_dir) + File::SEPARATOR) &&
               (!File.exist?(path) || File.realpath(path).start_with?(File.realpath(base_dir) + File::SEPARATOR))
      raise ArgumentError, "#{kind} escapes base_dir" unless inside

      path
    end
    private_class_method :resolve_uri

    def format_size(format)
      { "c" => 1, "C" => 1, "s<" => 2, "S<" => 2, "L<" => 4, "e" => 4 }.fetch(format)
    end
    private_class_method :format_size

    def normalize(value, component)
      return value.map { |item| normalize(item, component) } if value.is_a?(Array)

      case component
      when 5120 then [value / 127.0, -1.0].max
      when 5122 then [value / 32_767.0, -1.0].max
      when 5121 then value / 255.0
      when 5123 then value / 65_535.0
      when 5125 then value / 4_294_967_295.0
      else value
      end
    end
    private_class_method :normalize
  end

  def self.read_text(path)
    text = File.read(path, mode: "rb:BOM|UTF-8")
    # The byte order mark can also select UTF-16.
    text.valid_encoding? ? text.encode(Encoding::UTF_8) : text.force_encoding(Encoding::ISO_8859_1).encode(Encoding::UTF_8)
  end

  # Tessel reads JPEG files at a fraction of their size since 0.6.0.
  def self.decode_image(bytes, size)
    smaller = size && Gem::Version.new(Tessel::VERSION) >= Gem::Version.new("0.6.0")
    smaller ? Tessel.decode(bytes, min_size: [size, size]) : Tessel.decode(bytes)
  end

  # Builds a scene of one mesh. Points are arrays of x, y, and z or have these methods, and faces are arrays of three or more indices of points.
  def self.mesh(points, faces, normals: :keep, uvs: nil, colors: nil, material: nil, name: nil)
    Normals.check(normals)
    positions = points.map do |point|
      x, y, z, *rest = point.respond_to?(:z) ? [point.x, point.y, point.z] : point
      raise ArgumentError, "a point needs three finite numbers, got #{point.inspect}" unless rest.empty? && [x, y, z].all? { |value| value.is_a?(Numeric) && value.real? && value.to_f.finite? }

      Vec3.new(x: x.to_f, y: y.to_f, z: z.to_f)
    end
    raise ArgumentError, "material needs a Riggle::Material, got #{material.inspect}" unless material.nil? || material.is_a?(Material)
    { uvs: [uvs, 2..2, "two"], colors: [colors, 3..4, "three or four"] }.each do |option, (values, count, words)|
      values&.each do |entry|
        raise ArgumentError, "#{option} needs #{words} numbers for each point, got #{entry.inspect}" unless entry.is_a?(Array) && count.cover?(entry.length) && entry.all?(Numeric)
      end
      raise ArgumentError, "#{option} needs one entry for each of the #{positions.length} points, got #{values.length}" if values && values.length != positions.length
    end
    indices = faces.flat_map do |first, *others|
      raise ArgumentError, "a face needs three or more indices of points, got #{[first, *others].inspect}" unless others.length > 1 && [first, *others].all? { |index| index.is_a?(Integer) && index.between?(0, positions.length - 1) }

      others.each_cons(2).flat_map { |second, third| [first, second, third] }
    end
    primitive = Primitive.new(
      positions: positions, indices: indices, material: material,
      uvs: uvs&.map { |u, v| Vec2.new(x: u, y: v) },
      colors: colors&.map { |r, g, b, a| Color.new(r: r, g: g, b: b, a: a || 1.0) }
    )
    Normals.shade([primitive], normals)
    Scene.new(meshes: [Mesh.new(name: name, primitives: [primitive])], materials: [material].compact)
  end

  module_function

  def load(path, **options)
    Normals.check(options.fetch(:normals, :keep))
    case File.extname(path).downcase
    when ".obj" then OBJ.load(path, **options)
    when ".stl" then STL.load(path, **options)
    when ".ply" then PLY.load(path, **options)
    when ".3mf" then ThreeMF.load(path, **options)
    else GLTF.load(path, **options)
    end
  end
end

require_relative "riggle/meshopt"
require_relative "riggle/simplifier"
require_relative "riggle/stl"
require_relative "riggle/ply"
require_relative "riggle/threemf"
require_relative "riggle/glb"
require_relative "riggle/obj_writer"
