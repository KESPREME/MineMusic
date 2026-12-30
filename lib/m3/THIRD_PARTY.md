# Material shapes

The cubic coordinates in [m3_shape_data.dart](shapes/m3_shape_data.dart)
derive from [MaterialShapes.kt](https://github.com/androidx/androidx/blob/080d2b3e5326ba80392d93442c4a51a02dc22650/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/MaterialShapes.kt)
by the Android Open Source Project, copyright 2024.
[Apache License 2.0](shapes/LICENSE-AndroidX.txt) applies.

The conversion ran the 35 normalized getters with AndroidX graphics-shapes-desktop
1.1.0, using equivalent JVM point and matrix operations. Each contour was split
at the horizontal and vertical axes through (0.5, 0.5), then cycled to begin
at three o'clock. Pixel Triangle uses (0.27, 0.5) so every step faces away
from its center. Coordinates were rounded to six decimal places. Each row
holds the two controls and end anchor of one clockwise cubic.

The Dart matcher and painters are original. No AndroidX runtime is needed.
