defmodule Monty.Frameworks.Utils.SensorProcessing do
  @moduledoc """
  What a sensor module makes of a depth image.

  Mirrors `tbp/monty/frameworks/utils/sensor_processing.py`, which is a file of
  functions rather than classes — the curvature estimation, the patch
  normalisation, the surface normalisation. What is ported so far:

    * `log_sign/1` — **ported**: a signed logarithm, which is how a curvature
      becomes a feature a learning module can average;
    * `pixel_dist_to_center/3`, `weight_matrix/3`,
      `on_object_points_near_center/3` — **ported**: which pixels of a patch take
      part in a fit, and how much;
    * `surface_normal_total_least_squares/4` — **ported**: the plane through
      those pixels, whose least-spread direction is the surface normal, or `nil`
      when the patch does not determine one;
    * `principal_curvatures/4` — **ported**: the quadric fitted to the same
      pixels, whose first and second fundamental forms answer the two principal
      curvatures and their directions — a
      `Monty.Frameworks.Utils.SensorProcessing.PrincipalCurvatures`, or `nil`
      when the patch does not determine them (the 0.64 fit).

    * `arc_from_projection/3`, `directional_curvature/5`,
      `arc_length_corrected_displacement/6`, `unit_vector?/2` and
      `coplanar?/4` — **ported**: how far along a curved surface a movement
      really went, which is what a 2-D model is built from.

  Not ported: `surface_normal_naive/2` and
  `surface_normal_ordinary_least_squares/4` (Monty defaults to total least
  squares), and `surface_normal_sliding_window/…`.

  And one function that file does not have but its module uses:

    * `rgb2hsv/1` — reproduced from `skimage.color.rgb2hsv`, which is what
      `CameraSM` calls to turn the centre pixel into Monty's `hsv` feature. It
      is here rather than in the simulator because a simulator that invented its
      own hue would train a learning module on a different feature from Monty's.

  The two estimators take a point cloud in the shape the depth-to-points
  transform leaves it: one row per pixel, `[x, y, z, on_surface]`, in Monty's
  order — so `center_id` is a row index and a patch's width is the square root of
  its row count. `Monty.Simulators.Synthetic.SensorModule` still reads the
  geometry a world reports rather than calling these; wiring them in is a step of
  its own.
  """

  @doc """
  A signed logarithm: `sign(x) * ln(|x| + 1)`.

  Monty's `log_sign`, which scales a curvature without losing which way the
  surface bends — a convex surface has negative principal curvatures, and a
  plain logarithm would lose that. The `+ 1` keeps values near zero from
  running off to negative infinity.

      iex> Monty.Frameworks.Utils.SensorProcessing.log_sign(0.0)
      0.0

      iex> Monty.Frameworks.Utils.SensorProcessing.log_sign(-1.0)
      -0.6931471805599453
  """
  alias ExTbpMonty.Core.MatcherNif
  alias Monty.Frameworks.Utils.SensorProcessing.PrincipalCurvatures
  alias Monty.Frameworks.Utils.SpatialArithmetics
  alias Monty.Frameworks.Utils.SpatialArithmetics.TangentFrame
  alias Monty.Geometry.LinearAlgebra
  alias Monty.Geometry.Rotation

  # How wide a neighbourhood each fit uses, as a fraction of the patch: Monty's
  # own defaults, 3.2 for the plane and 2.13 for the quadric.
  @neighbor_patch_frac 3.2
  @curvature_patch_frac 2.13

  # How far the least-spread direction has to stand apart from the middle one to
  # be a surface normal at all, relative to the largest: Monty's
  # `MIN_RELATIVE_EIGENVALUE_GAP`.
  @min_relative_eigenvalue_gap 1.0e-6

  # The relative size below which an eigenvalue of the fit's normal equations
  # counts as zero when the rank is taken: Monty's `MIN_RELATIVE_EIGENVALUE`.
  @min_relative_eigenvalue 1.0e-12

  @spec log_sign(number() | [number()]) :: float() | [float()]
  def log_sign(value) when is_number(value) do
    sign = if value < 0, do: -1.0, else: 1.0
    sign * :math.log(abs(value) + 1.0)
  end

  def log_sign(values) when is_list(values), do: Enum.map(values, &log_sign/1)

  # Monty's `FLAT_THRESHOLD`: below this product of curvature and projection, the
  # arc and the chord differ by less than the noise in either.
  @flat_threshold 0.001

  @doc "Monty's `FLAT_THRESHOLD`, for a caller that wants to pass its own."
  @spec flat_threshold() :: float()
  def flat_threshold, do: @flat_threshold

  @doc """
  The true distance along a curved surface, from its straight-line projection.

  A sensor that moves along a surface measures a chord in the tangent plane, and
  a chord is shorter than the arc it subtends. On a circle of curvature `k`,
  `projection = sin(k · arc) / k`, so the arc is `asin(k · projection) / k` —
  Monty's `arc_from_projection`.

  Two guards, both about not believing the circle where it cannot apply: a
  product below `threshold` is flat enough that the correction is noise, and one
  at or above 1 says the step reached the far side of the circle, which is not a
  circle any more. Both return the projection unchanged.

      iex> Monty.Frameworks.Utils.SensorProcessing.arc_from_projection(0.5, 1.0)
      0.5235987755982989
  """
  @spec arc_from_projection(number(), number(), number()) :: float()
  def arc_from_projection(tangent_projection, curvature, threshold \\ @flat_threshold) do
    projection = tangent_projection * 1.0
    product = abs(curvature) * abs(projection)

    cond do
      product < threshold -> projection
      product >= 1.0 -> projection
      true -> :math.asin(product) / abs(curvature) * sign_of(projection)
    end
  end

  # numpy's `copysign`, which is what makes the sign of the angle follow the
  # projection rather than the curvature — a concave surface moves backwards.
  defp sign_of(value) when value < 0, do: -1.0
  defp sign_of(_value), do: 1.0

  @doc "Whether a vector has unit length, to `tolerance` — Monty's `is_unit_vector`."
  @spec unit_vector?([number()], float()) :: boolean()
  def unit_vector?(vector, tolerance \\ 1.0e-6),
    do: abs(SpatialArithmetics.magnitude(vector) - 1.0) <= tolerance

  @doc """
  Whether a vector lies in the plane two others span.

  `|v · (b1 × b2)|` against `tolerance`: a direction with any component out of
  the plane has a curvature that the two principal curvatures do not describe.
  """
  @spec coplanar?([number()], [number()], [number()], float()) :: boolean()
  def coplanar?(basis_1, basis_2, vector, tolerance \\ 1.0e-6) do
    plane_normal = SpatialArithmetics.cross(basis_1, basis_2)
    out_of_plane = abs(SpatialArithmetics.dot(vector, plane_normal))
    out_of_plane <= tolerance
  end

  @doc """
  The normal curvature in one direction, from the two principal curvatures.

  Euler's formula, `k(θ) = k₁cos²θ + k₂sin²θ`, where `θ` is the angle between the
  direction and the first principal direction. It holds only for the *principal*
  directions, which is why the two guards exist: directions that are not unit
  vectors, or a movement that is not in their plane, have no answer here and are
  refused rather than approximated.

  A movement of zero length has no direction, so it curves by nothing.
  """
  @spec directional_curvature([number()], float(), float(), [number()], [number()]) :: float()
  def directional_curvature(movement_direction, k1, k2, pc1_dir, pc2_dir) do
    unless unit_vector?(pc1_dir) and unit_vector?(pc2_dir) do
      raise ArgumentError, "The pc1_dir and pc2_dir must be unit vectors."
    end

    if SpatialArithmetics.magnitude(movement_direction) <= 1.0e-6 do
      0.0
    else
      move_hat = SpatialArithmetics.normalize(movement_direction)

      unless coplanar?(pc1_dir, pc2_dir, move_hat) do
        raise ArgumentError,
              "The movement_direction must lie in the plane of pc1_dir and pc2_dir."
      end

      cos_theta_squared = SpatialArithmetics.dot(move_hat, pc1_dir) ** 2
      k1 * cos_theta_squared + k2 * (1.0 - cos_theta_squared)
    end
  end

  @doc """
  A 2-D movement on a curved surface, corrected along each basis direction.

  Monty's `arc_length_corrected_displacement`: `{du, dv}` is what a flat surface
  would have measured, and the answer is how far the sensor really travelled
  along each direction, given the curvature in that direction. A 2-D model built
  from the chords instead would shrink every step on a curved patch.
  """
  @spec arc_length_corrected_displacement(
          float(),
          float(),
          [number()],
          [number()],
          [number()],
          Monty.Geometry.SurfacePoseVectors.t()
        ) :: {float(), float()}
  def arc_length_corrected_displacement(
        du,
        dv,
        basis_u,
        basis_v,
        principal_curvatures,
        curvature_pose_vectors
      ) do
    [k1, k2] = principal_curvatures
    pc1_dir = Monty.Geometry.SurfacePoseVectors.principal_curvature_1(curvature_pose_vectors)
    pc2_dir = Monty.Geometry.SurfacePoseVectors.principal_curvature_2(curvature_pose_vectors)

    {
      arc_from_projection(du, directional_curvature(basis_u, k1, k2, pc1_dir, pc2_dir)),
      arc_from_projection(dv, directional_curvature(basis_v, k1, k2, pc1_dir, pc2_dir))
    }
  end

  @doc """
  Point pair features: the four numbers that describe how two surface points sit
  relative to each other — Monty's `point_pair_features`.

  The line between them, its length, and the three angles it makes with the two
  surface normals and they with each other: `[length, angle(n_i, line),
  angle(n_j, line), angle(n_i, n_j)]`, in radians, with the line taken from `i`
  to `j`.

  A displacement module keeps these on every edge of a graph, so a step's
  displacement can be compared with a stored one however the object is turned.

      iex> Monty.Frameworks.Utils.SensorProcessing.point_pair_features(
      ...>   [0.0, 0.0, 0.0],
      ...>   [1.0, 0.0, 0.0],
      ...>   [1.0, 0.0, 0.0],
      ...>   [0.0, 1.0, 0.0]
      ...> )
      [1.0, 0.0, 1.5707963267948966, 1.5707963267948966]
  """
  @spec point_pair_features([number()], [number()], [number()], [number()]) :: [float()]
  def point_pair_features(pos_i, pos_j, normal_i, normal_j) do
    line = SpatialArithmetics.subtract(pos_j, pos_i)

    [
      SpatialArithmetics.magnitude(line),
      SpatialArithmetics.get_angle_between(normal_i, line),
      SpatialArithmetics.get_angle_between(normal_j, line),
      SpatialArithmetics.get_angle_between(normal_i, normal_j)
    ]
  end

  @doc """
  One `rgb` pixel as hue, saturation and value, each in `0..1`.

  `skimage.color.rgb2hsv`, whose conventions this follows: hue is the angle
  round the colour wheel divided by 360, so red is 0, green a third and blue two
  thirds; saturation is how far the colour is from grey; value is the brightest
  channel. A grey pixel has no hue to speak of and skimage answers 0 for it, as
  this does.

  What it also follows is `img_as_float`, which skimage applies before any of
  that: a pixel whose channels are integers is a `uint8` image and means
  `n / 255`, while a pixel of floats is already in `0..1`. Monty's `CameraSM`
  hands `rgb2hsv` a camera image, so this is the branch that is used in a run —
  and skipping it leaves the value channel on a 0..255 scale while hue and
  saturation are already unit-scaled, which is a percept no learning module can
  score against the graph it has.

      iex> Monty.Frameworks.Utils.SensorProcessing.rgb2hsv([1.0, 0.0, 0.0])
      [0.0, 1.0, 1.0]

      iex> Monty.Frameworks.Utils.SensorProcessing.rgb2hsv([255, 0, 0])
      [0.0, 1.0, 1.0]
  """
  @spec rgb2hsv([number()]) :: [float()]
  def rgb2hsv([red, green, blue]) do
    [red, green, blue] = as_unit([red, green, blue])

    brightest = max(red, max(green, blue))
    darkest = min(red, min(green, blue))
    delta = brightest - darkest

    [hue(red, green, blue, brightest, delta), saturation(brightest, delta), brightest]
  end

  # skimage's `img_as_float` scales a byte by the *reciprocal* of 255, and
  # `x * (1/255)` is not `x / 255` in the last bit: on a byte of 148 the two
  # answers are adjacent doubles, and a percept compared with Monty's has to
  # have his (`scripts/probe_percept_parity.exs`).
  @unit_step 1.0 / 255.0

  # skimage's `img_as_float`: integers are byte samples of a camera image.
  defp as_unit([red, green, blue])
       when is_integer(red) and is_integer(green) and is_integer(blue),
       do: [red * @unit_step, green * @unit_step, blue * @unit_step]

  defp as_unit(pixel), do: pixel

  defp saturation(brightest, _delta) when brightest == 0.0, do: 0.0

  defp saturation(brightest, delta), do: delta / brightest

  # No spread between the channels means no hue: the pixel is grey.
  defp hue(_red, _green, _blue, _brightest, delta) when delta == 0.0, do: 0.0

  defp hue(red, green, blue, brightest, delta) do
    degrees =
      cond do
        brightest == red -> 60.0 * (green - blue) / delta
        brightest == green -> 60.0 * ((blue - red) / delta + 2.0)
        true -> 60.0 * ((red - green) / delta + 4.0)
      end

    # A red-dominant pixel can come out negative: the wheel wraps at red.
    wrap(degrees / 360.0)
  end

  defp wrap(hue) when hue < 0.0, do: wrap(hue + 1.0)
  defp wrap(hue) when hue >= 1.0, do: wrap(hue - 1.0)
  defp wrap(hue), do: hue

  @doc """
  The surface normal at the middle of a patch, or `nil` when there is none to
  have.

  Total least squares: the plane the neighbourhood's points lie in least badly.
  Its normal is the direction of least spread — the eigenvector of their
  covariance with the smallest eigenvalue. `direction_to_sensor` only decides
  which way along that line the answer points: an eigenvector's sign is
  arbitrary, so the answer is flipped to face the sensor that saw it.

  Options: `:neighbor_patch_frac`, how wide the neighbourhood is as a fraction
  of the patch's width.

  `nil` when the middle pixel is not on the object, or when the points have no
  unique least-spread direction — Monty's `_is_degenerate_patch`: fewer than
  three points, points on one line, or points all in one place.
  """
  @spec surface_normal_total_least_squares(
          [[float()]],
          non_neg_integer(),
          [float()],
          keyword()
        ) :: [float()] | nil
  def surface_normal_total_least_squares(
        point_cloud,
        center_id,
        direction_to_sensor,
        options \\ []
      ) do
    if on_object?(point_cloud, center_id) do
      neighbors =
        on_object_points_near_center(
          point_cloud,
          center_id,
          Keyword.get(options, :neighbor_patch_frac, @neighbor_patch_frac)
        )

      eigen = covariance_eigen(neighbors)

      if degenerate_patch?(Enum.map(eigen, &elem(&1, 0))) do
        nil
      else
        {_smallest, normal} = hd(eigen)
        align_with_view(normal, direction_to_sensor)
      end
    end
  end

  # The covariance of the neighbourhood, and its eigen decomposition ascending —
  # `np.cov(neighbors, rowvar=False, bias=True)`: the deviations from the mean,
  # divided by the count, so the answer is the same for a patch of any size.
  defp covariance_eigen([]), do: []

  defp covariance_eigen(points) do
    count = length(points)
    {sum_x, sum_y, sum_z} = sum_of(points)

    centered =
      Enum.map(points, fn [x, y, z | _rest] ->
        [x - sum_x / count, y - sum_y / count, z - sum_z / count]
      end)

    {xx, xy, xz, yy, yz, zz} =
      Enum.reduce(centered, {0.0, 0.0, 0.0, 0.0, 0.0, 0.0}, fn [x, y, z], {xx, xy, xz, yy, yz, zz} ->
        {xx + x * x, xy + x * y, xz + x * z, yy + y * y, yz + y * z, zz + z * z}
      end)

    covariance = [
      [xx / count, xy / count, xz / count],
      [xy / count, yy / count, yz / count],
      [xz / count, yz / count, zz / count]
    ]

    LinearAlgebra.symmetric_eigen(covariance)
  end

  defp sum_of(points) do
    Enum.reduce(points, {0.0, 0.0, 0.0}, fn [x, y, z | _rest], {sum_x, sum_y, sum_z} ->
      {sum_x + x, sum_y + y, sum_z + z}
    end)
  end

  # Monty's `_is_degenerate_patch`: the least-spread direction is the surface
  # normal only when it is separated from the middle eigenvalue, relative to the
  # largest. A patch with no spread at all, or whose points lie on one line, has
  # no unique normal.
  defp degenerate_patch?([smallest, middle, largest]) do
    if largest <= 0.0 do
      true
    else
      (middle - smallest) / largest <= @min_relative_eigenvalue_gap
    end
  end

  defp degenerate_patch?(_not_three_eigenvalues), do: true

  defp align_with_view(normal, view_direction) do
    if SpatialArithmetics.dot(view_direction, normal) < 0.0,
      do: SpatialArithmetics.scale(normal, -1.0),
      else: normal
  end

  @doc """
  The principal curvatures at the middle of a patch, and their directions, or
  `nil` when the patch does not determine them.

  A quadric is fitted to the patch's on-object points, in the tangent plane of
  the surface normal, measured from the middle of the patch:

      h(u, v) = h₀ + h_u·u + h_v·v + h_uu·u²/2 + h_uv·u·v + h_vv·v²/2

  Its first and second fundamental forms answer the curvatures: the two
  eigenvalues of the shape operator between them are the principal curvatures,
  `pc1` the larger, and `pc2_direction` is the cross product that completes
  `(surface_normal, pc1_direction, pc2_direction)` to a right-handed frame.

  The fit is in units of the patch's own size — the offsets are divided by the
  largest of them, and the curvatures by it again at the end — so the same
  surface at two distances reads the same.

  Options: `:neighbor_patch_frac` (how wide the Gaussian that weights the fit
  is) and `:weighted`.

  `nil` when the middle pixel is not on the object, when the on-object points
  all coincide, or when they do not pin a unique quadric down: fewer than six
  of them, or all on one conic.
  """
  @spec principal_curvatures([[float()]], non_neg_integer(), [float()], keyword()) ::
          PrincipalCurvatures.t() | nil
  def principal_curvatures(point_cloud, center_id, surface_normal, options \\ []) do
    case native_curvatures(point_cloud, center_id, surface_normal, options) do
      {:ok, curvatures} -> curvatures
      :read_the_reference -> reference_curvatures(point_cloud, center_id, surface_normal, options)
    end
  end

  defp reference_curvatures(point_cloud, center_id, surface_normal, options) do
    if on_object?(point_cloud, center_id) do
      fit_curvatures(point_cloud, center_id, surface_normal, options)
    end
  end

  # The same fit, one native call for the whole patch.
  #
  # The patch is four numbers a pixel — where it is and whether it is on the
  # object — and the answer is the two curvatures and their directions. What the
  # reference pays for a 64×64 patch is a list per pixel and a Jacobi sweep:
  # 3 800 µs and 465 000 reductions against the kernel's 310 µs and 28 000
  # (`scripts/probe_curvature_cost.exs`, both ways in one run).
  defp native_curvatures(point_cloud, center_id, surface_normal, options) do
    with true <- MatcherNif.loaded?(),
         {points, stride} when is_binary(points) <- cloud_bytes(point_cloud) do
      answer =
        MatcherNif.principal_curvatures(
          points,
          stride,
          center_id,
          params_bytes(surface_normal),
          params_bytes([
            Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac),
            if(Keyword.get(options, :weighted, true), do: 1.0, else: 0.0)
          ])
        )

      {:ok, read_curvatures(answer)}
    else
      _read_the_reference -> :read_the_reference
    end
  end

  # The patch as the bytes a kernel reads, or `nil` when its rows are not all the
  # same length — a kernel reads one row after another, and rows of different
  # widths would have it read one pixel's numbers as another's.
  defp cloud_bytes([]), do: nil

  defp cloud_bytes([first | _rest] = point_cloud) do
    stride = length(first)

    if Enum.all?(point_cloud, &(length(&1) == stride)) do
      {encode_cloud(point_cloud, stride), stride}
    else
      nil
    end
  end

  # A pixel row is four numbers, and matching them in the row keeps one binary
  # per row: the nested comprehension this replaces built a binary a value at a
  # time and measured five times the reductions and twice the wall time of one
  # 64×64 patch. A row of another width still takes the general encoder.
  defp encode_cloud(point_cloud, 4) do
    for [x, y, z, mask] <- point_cloud, into: <<>> do
      <<x * 1.0::float-64-little, y * 1.0::float-64-little, z * 1.0::float-64-little,
        mask * 1.0::float-64-little>>
    end
  end

  defp encode_cloud(point_cloud, _stride) do
    for row <- point_cloud, value <- row, into: <<>>, do: <<value * 1.0::float-64-little>>
  end

  defp params_bytes(values) do
    for value <- values, into: <<>>, do: <<value * 1.0::float-64-little>>
  end

  # The kernel answers nine f64, the last saying whether the fit is defined at
  # all — zeros and a zero where the reference answers `nil`.
  defp read_curvatures(
         <<pc1::float-64-little, pc2::float-64-little, d1x::float-64-little, d1y::float-64-little,
           d1z::float-64-little, d2x::float-64-little, d2y::float-64-little, d2z::float-64-little,
           valid::float-64-little>>
       ) do
    if valid == 0.0 do
      nil
    else
      %PrincipalCurvatures{
        pc1_curvature: pc1,
        pc2_curvature: pc2,
        pc1_direction: [d1x, d1y, d1z],
        pc2_direction: [d2x, d2y, d2z]
      }
    end
  end

  defp fit_curvatures(point_cloud, center_id, surface_normal, options) do
    [center_x, center_y, center_z | _rest] = Enum.at(point_cloud, center_id)

    offsets =
      point_cloud
      |> Enum.filter(&on_surface?/1)
      |> Enum.map(fn [x, y, z | _rest] -> [x - center_x, y - center_y, z - center_z] end)

    length_scale = largest_offset(offsets)

    if length_scale == 0.0 do
      nil
    else
      offsets = Enum.map(offsets, fn point -> SpatialArithmetics.scale(point, 1.0 / length_scale) end)
      curvatures(offsets, point_cloud, center_id, surface_normal, length_scale, options)
    end
  end

  defp largest_offset(offsets) do
    offsets
    |> List.flatten()
    |> Enum.map(&abs/1)
    |> Enum.max(fn -> 0.0 end)
  end

  defp curvatures(offsets, point_cloud, center_id, surface_normal, length_scale, options) do
    frame = TangentFrame.new(surface_normal)
    across = TangentFrame.basis_u(frame)
    down = TangentFrame.basis_v(frame)

    u = Enum.map(offsets, &SpatialArithmetics.dot(&1, across))
    v = Enum.map(offsets, &SpatialArithmetics.dot(&1, down))
    height = Enum.map(offsets, &SpatialArithmetics.dot(&1, surface_normal))
    weights = fit_weights(point_cloud, center_id, options)

    with {:ok, [_h0, h_u, h_v, h_uu, h_uv, h_vv]} <-
           fit_quadratic_surface(u, v, height, weights),
         {first_form, second_form} <- fundamental_forms(h_u, h_v, h_uu, h_uv, h_vv),
         {:ok, eigen} <-
           LinearAlgebra.generalized_symmetric_eigen(second_form, first_form) do
      [{pc2, _direction_2}, {pc1, [pc1_u, pc1_v]}] = eigen

      pc1_direction =
        [across, down]
        |> Enum.zip([pc1_u, pc1_v])
        |> Enum.reduce([0.0, 0.0, 0.0], fn {basis, coefficient}, sum ->
          SpatialArithmetics.add(sum, SpatialArithmetics.scale(basis, coefficient))
        end)
        |> SpatialArithmetics.normalize()

      %PrincipalCurvatures{
        pc1_curvature: pc1 / length_scale,
        pc2_curvature: pc2 / length_scale,
        pc1_direction: pc1_direction,
        pc2_direction: SpatialArithmetics.cross(surface_normal, pc1_direction)
      }
    else
      _not_defined -> nil
    end
  end

  # A Gaussian weight per pixel of the whole patch, kept for the pixels the fit
  # uses — or the same weight for each of them, when the fit is unweighted.
  defp fit_weights(point_cloud, center_id, options) do
    if Keyword.get(options, :weighted, true) do
      weight_matrix(length(point_cloud), center_id,
        neighbor_patch_frac: Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac)
      )
      |> Enum.zip(point_cloud)
      |> Enum.filter(fn {_weight, row} -> on_surface?(row) end)
      |> Enum.map(fn {weight, _row} -> weight end)
    else
      point_cloud
      |> Enum.filter(&on_surface?/1)
      |> Enum.map(fn _row -> 1.0 end)
    end
  end

  # The six terms of the quadric — `h₀ + h_u·u + h_v·v + h_uu·u²/2 + h_uv·u·v +
  # h_vv·v²/2` — as the monomial each one is: its exponents in `u` and `v`, and
  # the half the second derivatives bring.
  @quadric_terms [{0, 0, 1.0}, {1, 0, 1.0}, {0, 1, 1.0}, {2, 0, 0.5}, {1, 1, 1.0}, {0, 2, 0.5}]

  # The weighted least-squares fit of the quadric's six coefficients:
  # `Xᵀ W X c = Xᵀ W h`, solved when `Xᵀ W X` has full rank. Monty asks for the
  # numerical rank of that matrix — a patch of fewer than six on-object points,
  # or one whose points lie on a conic, leaves it short — and refuses the fit
  # when it is short rather than solving for something that is not there.
  #
  # Both sides are weighted moments of the patch: every `Σ w·uⁱ·vʲ` with
  # `i + j ≤ 4`, and every `Σ w·h·uⁱ·vʲ` with `i + j ≤ 2`. Every cell of the
  # normal matrix is one of those moments — the product of two terms is a
  # monomial — so one walk over the points sums them all, where building the
  # design matrix and multiplying it out walked the patch thirty-six times.
  defp fit_quadratic_surface(u, v, height, weights) do
    {moments, right} = weighted_moments(u, v, height, weights)

    normal_matrix =
      for {u_exponent, v_exponent, scale} <- @quadric_terms do
        for {other_u, other_v, other_scale} <- @quadric_terms do
          scale * other_scale *
            Map.fetch!(moments, {u_exponent + other_u, v_exponent + other_v})
        end
      end

    right =
      for {u_exponent, v_exponent, scale} <- @quadric_terms do
        scale * Map.fetch!(right, {u_exponent, v_exponent})
      end

    if full_rank?(normal_matrix) do
      LinearAlgebra.solve(normal_matrix, right)
    else
      :undetermined
    end
  end

  defp weighted_moments(u, v, height, weights) do
    {m00, m10, m01, m20, m11, m02, m30, m21, m12, m03, m40, m31, m22, m13, m04, r00, r10, r01,
     r20, r11, r02} =
      Enum.zip([u, v, height, weights])
      |> Enum.reduce(
        {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
         0.0, 0.0, 0.0, 0.0},
        fn {u, v, h, w},
           {m00, m10, m01, m20, m11, m02, m30, m21, m12, m03, m40, m31, m22, m13, m04, r00, r10,
            r01, r20, r11, r02} ->
          wu = w * u
          wv = w * v
          wu2 = wu * u
          wuv = wu * v
          wv2 = wv * v
          wu3 = wu2 * u
          wu2v = wu2 * v
          wuv2 = wuv * v
          wv3 = wv2 * v
          wh = w * h

          {m00 + w, m10 + wu, m01 + wv, m20 + wu2, m11 + wuv, m02 + wv2, m30 + wu3, m21 + wu2v,
           m12 + wuv2, m03 + wv3, m40 + wu3 * u, m31 + wu3 * v, m22 + wu2v * v, m13 + wuv2 * v,
           m04 + wv3 * v, r00 + wh, r10 + wh * u, r01 + wh * v, r20 + wh * u * u, r11 + wh * u * v,
           r02 + wh * v * v}
        end
      )

    {%{
       {0, 0} => m00,
       {1, 0} => m10,
       {0, 1} => m01,
       {2, 0} => m20,
       {1, 1} => m11,
       {0, 2} => m02,
       {3, 0} => m30,
       {2, 1} => m21,
       {1, 2} => m12,
       {0, 3} => m03,
       {4, 0} => m40,
       {3, 1} => m31,
       {2, 2} => m22,
       {1, 3} => m13,
       {0, 4} => m04
     },
     %{
       {0, 0} => r00,
       {1, 0} => r10,
       {0, 1} => r01,
       {2, 0} => r20,
       {1, 1} => r11,
       {0, 2} => r02
     }}
  end

  # Full rank by the same test numpy makes: no eigenvalue of `Xᵀ W X` is within
  # a relative 1e-12 of the largest.
  defp full_rank?(normal_matrix) do
    eigenvalues = normal_matrix |> LinearAlgebra.symmetric_eigen() |> Enum.map(&elem(&1, 0))
    largest = eigenvalues |> Enum.map(&abs/1) |> Enum.max(fn -> 0.0 end)

    Enum.count(eigenvalues, &(abs(&1) > largest * @min_relative_eigenvalue)) ==
      length(eigenvalues)
  end

  # The first and second fundamental forms, from the six coefficients: the
  # first measures lengths on the fitted surface and the second how it bends,
  # and the principal curvatures and directions are the eigenpairs of one
  # against the other.
  defp fundamental_forms(h_u, h_v, h_uu, h_uv, h_vv) do
    first_form = [[1.0 + h_u * h_u, h_u * h_v], [h_u * h_v, 1.0 + h_v * h_v]]
    curvature = 1.0 / :math.sqrt(1.0 + h_u * h_u + h_v * h_v)
    second_form = [[h_uu * curvature, h_uv * curvature], [h_uv * curvature, h_vv * curvature]]

    {first_form, second_form}
  end

  @doc """
  A value clipped into a range and square-rooted, keeping its sign.

  `scale_clip`, which brings a Gaussian or mean curvature into a range a learning
  module can use and softens the outliers: the square root of anything clipped to
  `[-clip, clip]`, signed as the input was.
  """
  @spec scale_clip(number(), number()) :: float()
  def scale_clip(value, clip) do
    clipped = value |> max(-clip) |> min(clip)
    sign(clipped) * :math.sqrt(abs(clipped))
  end

  defp sign(value) when value < 0.0, do: -1.0
  defp sign(value) when value > 0.0, do: 1.0
  defp sign(_zero), do: 0.0

  @doc """
  Every pixel's distance from the middle of the patch, in pixels.

  The patch is square, and its rows are one pixel each, so the width is the
  square root of the row count — Monty's own assumption. Distances are what a
  neighbourhood and a weight are decided by.
  """
  @spec pixel_dist_to_center(pos_integer(), pos_integer(), non_neg_integer()) :: [float()]
  def pixel_dist_to_center(n_points, patch_width, center_id) do
    center_row = div(center_id, patch_width)
    center_column = rem(center_id, patch_width)

    for index <- 0..(n_points - 1) do
      row = div(index, patch_width)
      column = rem(index, patch_width)

      :math.sqrt(
        (row - center_row) * (row - center_row) +
          (column - center_column) * (column - center_column)
      )
    end
  end

  @doc """
  A Gaussian weight per pixel of the patch, summing to one.

  The fit is a local one: a pixel `neighbor_patch_frac`-th of the patch away
  from the middle counts `e^-2` as much as the pixel at the middle, so the
  quadric follows the surface near the point the sensor is reporting rather than
  the whole patch.
  """
  @spec weight_matrix(pos_integer(), non_neg_integer(), keyword()) :: [float()]
  def weight_matrix(n_points, center_id, options \\ []) do
    patch_width = patch_width(n_points)
    sigma = patch_width / Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac)
    normaliser = :math.sqrt(2.0 * :math.pi()) * sigma

    weights =
      Enum.map(pixel_dist_to_center(n_points, patch_width, center_id), fn distance ->
        1.0 / normaliser * :math.exp(-distance * distance / (2.0 * sigma * sigma))
      end)

    total = Enum.sum(weights)
    Enum.map(weights, &(&1 / total))
  end

  @doc """
  The on-object points of the patch within a pixel radius of its middle.

  The radius is the patch's width divided by `neighbor_patch_frac`, so the
  neighbourhood is a disc of the patch — a normal fitted across points that are
  not on the object is a normal of nothing. The points are answered where they
  are, not relative to the middle.
  """
  @spec on_object_points_near_center([[float()]], non_neg_integer(), float()) :: [Rotation.vector()]
  def on_object_points_near_center(point_cloud, center_id, neighbor_patch_frac) do
    width = patch_width(length(point_cloud))
    radius = width / neighbor_patch_frac

    point_cloud
    |> Enum.with_index()
    |> Enum.filter(fn {row, index} ->
      on_surface?(row) and pixel_distance(index, center_id, width) <= radius
    end)
    |> Enum.map(fn {row, _index} -> Enum.take(row, 3) end)
  end

  # How far a pixel is from the patch's middle, in pixels.
  defp pixel_distance(index, center_id, width) do
    row = div(index, width) - div(center_id, width)
    column = rem(index, width) - rem(center_id, width)
    :math.sqrt(row * row + column * column)
  end

  # A row is a pixel's place and whether it is on the object: the mask is its
  # last number, and a patch's rows are four numbers, so it is matched rather
  # than found.
  defp on_surface?([_x, _y, _z, mask | _rest]), do: mask > 0.0
  defp on_surface?(row), do: List.last(row) > 0.0

  defp patch_width(n_points), do: n_points |> :math.sqrt() |> round()

  # Whether the middle pixel of the patch is on the object, which is Monty's
  # precondition for estimating anything about the surface there.
  defp on_object?(point_cloud, center_id) do
    List.last(Enum.at(point_cloud, center_id)) > 0.0
  end
end
