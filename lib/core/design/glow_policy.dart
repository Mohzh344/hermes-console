/// Política global de brillos de la rama perf/a16-jank.
///
/// Cada BoxShadow con blur y cada glow radial es un pase de desenfoque extra
/// por elemento y por frame; en la GPU del objetivo (Mali-G57) una lista de
/// tarjetas "con halo" no llega al presupuesto de 11 ms de los 90 Hz. La
/// política apaga esa capa entera: superficies planas y opacas (junto a
/// [FrostedBackdropPolicy.opaqueChrome], que ya quitó los blur de fondo).
///
/// Los tests no tocan este flag: conservan el aspecto upstream.
abstract final class HermesGlowPolicy {
  /// true = sin brillos: ni sombras con blur, ni glows radiales, ni sheen de
  /// cristal, ni luz ambiente pintada. La app lo activa en main().
  static bool flat = false;
}
