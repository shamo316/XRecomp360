// Batman: Arkham Asylum, Game of the Year Edition (5343080B, media 1BBF41A8). Put this below the first include in src/<project>_hooks.cpp.
#include <cstring>

#include <rex/ppc/hook.h>

#ifdef __PROSPERO__
extern "C" int wsi_videoout_set_flip_rate(int rate);
#endif

// The game draws its picture in strips with MSAA. In ReXGlue 0.15.0 light and shadows go missing then. This function sets several graphics
// switches once. The one at 0x833992D8 turns the strips on, so it keeps its old value. Edges get a little rougher.
REX_EXTERN(__imp__sub_82878A70);
REX_HOOK_RAW(sub_82878A70) {
  rex::u32 strips;
  std::memcpy(&strips, base + 0x833992D8u, sizeof strips);
  __imp__sub_82878A70(ctx, base);
  std::memcpy(base + 0x833992D8u, &strips, sizeof strips);
#ifdef __PROSPERO__
  // The game makes 30 pictures a second. Each one stays for at least two refreshes of a 60 Hz screen, so that they are shown equally long.
  wsi_videoout_set_flip_rate(1);
#endif
}
