/// How far past the artwork's bottom edge pure wash is held before the wash
/// is allowed to ramp or show mesh blobs. Covers the clip edge + veil tail.
/// The wash's departure must be slope ~0 across the clip edge, or the eye
/// finds the kink (see BitChord `ArtworkWash.kt` on gradient stops).
const double kSeamOverhang = 48.0;
