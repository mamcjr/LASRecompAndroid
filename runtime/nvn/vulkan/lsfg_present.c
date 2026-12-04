// Whole-frame LSFG integration, MIT. Adapted from TOTKDroid's framegen.c;
// the optional compute implementation in lsfg/ is GPL-3.0-or-later.
#ifdef __ANDROID__
#include <SDL3/SDL.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "../../paths.h"
#include "../../settings.h"
#include "vk.h"
#include "lsfg_present.h"
#include "lsfg_budget.h"
#ifdef LAS_LSFG
#include "lsfg/lsfg.h"
#endif

static pthread_mutex_t status_lock = PTHREAD_MUTEX_INITIALIZER;
static char status_message[700] = "Off";
static atomic_bool reload_dll;
static uint64_t presented_frames;

bool lsfg_enabled(void) { return fg_any_enabled() && g_settings.frame_gen_backend == FRAME_GEN_LSFG; }
void lsfg_status_text(char *out, size_t size) {
    pthread_mutex_lock(&status_lock);
    snprintf(out, size, "%s", status_message);
    pthread_mutex_unlock(&status_lock);
}
static void status(const char *message) {
    pthread_mutex_lock(&status_lock);
    if (strcmp(status_message, message)) LOG("[lsfg] %s\n", message);
    snprintf(status_message, sizeof status_message, "%s", message);
    pthread_mutex_unlock(&status_lock);
}
void lsfg_dll_imported(void) { atomic_store(&reload_dll, true); }
void lsfg_frame_presented(void) { presented_frames++; }
uint64_t lsfg_presented_frames(void) { return presented_frames; }

#ifndef LAS_LSFG
bool lsfg_built(void) { return false; }
void lsfg_reset_history(void) {}
int lsfg_prepare(TexBackend *image, uint64_t frame, uint64_t surface, double *hold, TexBackend **output) {
    (void)image; (void)frame; (void)surface; (void)output;
    *hold = 0;
    status(lsfg_enabled() ? "LSFG is not included in this build" : "Off");
    return 0;
}
#else
bool lsfg_built(void) { return true; }
static struct {
    lsfg_modules modules;
    lsfg_chain *chain;
    lsfg_pacer pacer;
    TexBackend output[LSFG_MAX_GENERATIONS];
    VkImageView views[LSFG_MAX_GENERATIONS];
    uint64_t count, last_frame, surface, last_ns;
    uint32_t warm;
    double interval;
    LsfgBudget budget;
    float display_hz;
    int fps_mode, present_interval;
    bool active, failed;
} F;

void lsfg_reset_history(void) {
    lsfg_pacer_reset(&F.pacer);
    F.count = F.warm = 0;
    F.last_ns = F.last_frame = F.surface = 0;
    F.interval = 0;
    F.budget.generated = false;
}

static void teardown(void) {
    lsfg_reset_history();
    F.budget = (LsfgBudget){0};
    if (!F.chain && !F.output[0].image) return;
    // All generated images from earlier presents have been submitted. Wait before
    // freeing descriptor inputs/outputs; current game commands use neither.
    vkDeviceWaitIdle(g_vk.dev);
    lsfg_chain_free(F.chain);
    F.chain = NULL;
    for (int i = 0; i < LSFG_MAX_GENERATIONS; i++) {
        TexBackend *t = &F.output[i];
        if (F.views[i]) vkDestroyImageView(g_vk.dev, F.views[i], NULL);
        F.views[i] = VK_NULL_HANDLE;
        if (t->image) { vk_views_forget(t); vmaDestroyImage(g_vk.vma, t->image, t->mem); }
        memset(t, 0, sizeof *t);
    }
}

static bool device_ok(void) {
    VkPhysicalDeviceFeatures f;
    vkGetPhysicalDeviceFeatures(g_vk.phys, &f);
    const char *missing = !g_vk.shader_float16 ? "shaderFloat16"
                        : !f.shaderStorageImageExtendedFormats ? "extended storage image formats"
                        : !f.shaderStorageImageWriteWithoutFormat ? "storage image writes without format" : NULL;
    const VkPhysicalDeviceLimits *limits = &g_vk.props.limits;
    if (!missing && (limits->maxPerStageDescriptorStorageImages < 7 || limits->maxDescriptorSetStorageImages < 7))
        missing = "seven storage images per compute stage";
    const VkFormat formats[] = {VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R8_UNORM, VK_FORMAT_R16G16B16A16_SFLOAT};
    for (int i = 0; i < 3 && !missing; i++) {
        VkFormatProperties p;
        vkGetPhysicalDeviceFormatProperties(g_vk.phys, formats[i], &p);
        if (!(p.optimalTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT) ||
            !(p.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT)) missing = "required image formats";
    }
    if (missing) {
        char message[180];
        snprintf(message, sizeof message, "Unavailable: GPU lacks %s", missing);
        status(message);
    }
    return !missing;
}

static bool load(void) {
    if (F.failed) return false;
    if (F.modules.n) return true;
    if (!device_ok()) { F.failed = true; return false; }
    char path[1024];
    const char *override = getenv("LARECOMP_LSFG_DLL");
    snprintf(path, sizeof path, "%s/Lossless.dll", rt_data_root());
    if (override && *override) snprintf(path, sizeof path, "%s", override);
    else if (access(path, R_OK) != 0) {
        static const char *const paths[] = {"/storage/emulated/0/LSFG/Lossless.dll",
            "/storage/emulated/0/Download/Lossless.dll", "/storage/emulated/0/Documents/Emulation/bios/Lossless.dll",
            "/storage/emulated/0/Switch2/Lossless.dll", "/storage/emulated/0/Lossless.dll"};
        for (size_t i = 0; i < sizeof paths / sizeof *paths; i++)
            if (access(paths[i], R_OK) == 0) { snprintf(path, sizeof path, "%s", paths[i]); break; }
    }
    int result = lsfg_dll_load(path, &F.modules);
    if (result) {
        char message[700];
        snprintf(message, sizeof message, "Unavailable: %s. Import a compatible Lossless.dll below.", lsfg_status_name(result));
        status(message);
        F.failed = true;
        return false;
    }
    LOG("[lsfg] loaded %d shaders from %s\n", F.modules.n, path);
    return true;
}

static bool rebuild(uint32_t width, uint32_t height) {
    teardown();
    VkImage images[LSFG_MAX_GENERATIONS];
    for (int i = 0; i < LSFG_MAX_GENERATIONS; i++) {
        TexBackend *t = &F.output[i];
        VkImageCreateInfo ci = {.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D,
            .format = VK_FORMAT_R8G8B8A8_UNORM, .extent = {width, height, 1}, .mipLevels = 1, .arrayLayers = 1,
            .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL,
            .usage = VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_SAMPLED_BIT |
                     VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT};
        VmaAllocationCreateInfo ai = {.usage = VMA_MEMORY_USAGE_AUTO_PREFER_DEVICE};
        if (vmaCreateImage(g_vk.vma, &ci, &ai, &t->image, &t->mem, NULL) != VK_SUCCESS) goto fail;
        t->format = ci.format; t->base_type = VK_IMAGE_VIEW_TYPE_2D; t->aspect = VK_IMAGE_ASPECT_COLOR_BIT;
        t->width = width; t->height = height; t->depth = t->layers = t->levels = t->samples = 1;
        t->gpu_owned = t->uploaded = true;
        VkImageViewCreateInfo vi = {.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = t->image,
            .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = t->format,
            .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
        if (vkCreateImageView(g_vk.dev, &vi, NULL, &F.views[i]) != VK_SUCCESS) goto fail;
        images[i] = t->image;
    }
    F.chain = lsfg_chain_new(&F.modules, (VkExtent2D){width, height}, 0.75f, images, F.views);
    if (F.chain) return true;
fail:
    teardown();
    F.failed = true;
    status("Unavailable: LSFG pipeline allocation/creation failed (see log)");
    return false;
}

int lsfg_prepare(TexBackend *b, uint64_t frame, uint64_t surface, double *hold, TexBackend **output) {
    *hold = 0;
    bool active = lsfg_enabled();
    if (atomic_exchange(&reload_dll, false)) {
        teardown();
        lsfg_modules_free(&F.modules);
        F.failed = false;
    }
    if (active != F.active) {
        teardown();
        F.failed = false;
        F.active = active;
    }
    if (!active) { status("Off"); return 0; }
    uint64_t now = SDL_GetTicksNS();
    extern float plat_display_hz(void);
    float hz = plat_display_hz();
    extern int g_present_interval;
    if (F.display_hz != hz || F.fps_mode != g_settings.fps_mode || F.present_interval != g_present_interval) {
        lsfg_reset_history(); F.budget = (LsfgBudget){0};
        F.display_hz = hz; F.fps_mode = g_settings.fps_mode; F.present_interval = g_present_interval;
    }
    double fallback = g_settings.fps_mode == 1 || g_present_interval >= 2 ? 1.0 / 30 : 1.0 / 60;
    int budget = lsfg_budget_step(&F.budget, now / 1e9, hz, fallback);
    if (budget != LSFG_BUDGET_READY) {
        lsfg_reset_history();
        status(budget == LSFG_BUDGET_PAUSED ? "Paused: frame time budget exceeded; retrying in 5 seconds" :
               "Waiting: display refresh rate is unknown or too low for LSFG 2x");
        return 0;
    }
    if (!b || !b->image || b->aspect != VK_IMAGE_ASPECT_COLOR_BIT || b->samples != 1) {
        lsfg_reset_history();
        status("Waiting for a game image");
        return 0;
    }
    if (!load()) return 0;
    // Preserve encoded values for RGBA sRGB rather than letting a blit decode
    // them. Unorm BGRA uses a blit to reorder channels. Other formats fall back.
    bool copy = b->format == VK_FORMAT_R8G8B8A8_UNORM || b->format == VK_FORMAT_R8G8B8A8_SRGB;
    if (!copy && b->format != VK_FORMAT_B8G8R8A8_UNORM) {
        lsfg_reset_history();
        status("Unavailable: unsupported game image format");
        return 0;
    }
    if (!copy) {
        VkFormatProperties src, dst;
        vkGetPhysicalDeviceFormatProperties(g_vk.phys, b->format, &src);
        vkGetPhysicalDeviceFormatProperties(g_vk.phys, VK_FORMAT_R8G8B8A8_UNORM, &dst);
        if (!(src.optimalTilingFeatures & VK_FORMAT_FEATURE_BLIT_SRC_BIT) ||
            !(dst.optimalTilingFeatures & VK_FORMAT_FEATURE_BLIT_DST_BIT)) {
            lsfg_reset_history(); status("Unavailable: game image cannot be converted to RGBA8"); return 0;
        }
    }
    if (!F.chain || F.output[0].width != b->width || F.output[0].height != b->height)
        if (!rebuild(b->width, b->height)) return 0;
    if (F.count && (frame != F.last_frame + 1 || surface != F.surface)) lsfg_reset_history();
    F.last_frame = frame; F.surface = surface;
    if (F.last_ns) {
        double dt = (now - F.last_ns) / 1e9;
        if (dt > 0.1) { lsfg_reset_history(); F.last_frame = frame; F.surface = surface; }
        else F.interval = F.interval > 0 ? F.interval * 0.9 + dt * 0.1 : dt;
    }
    F.last_ns = now;
    lsfg_plan plan = lsfg_pacer_plan(&F.pacer, LSFG_MAX_GENERATIONS, 2, 0, now / 1e9);
    size_t generations = lsfg_history_generations(&F.warm, plan);
    double period = F.interval > 0 ? F.interval : 1.0 / 30;
    F.pacer.issued = generations;
    uint64_t count = F.count++;
    VkCommandBuffer cb = vk_cmd();
    vk_full_barrier(cb);
    VkImage input = lsfg_chain_input(F.chain, count);
    if (copy) {
        VkImageCopy region = {.srcSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1},
            .dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, .extent = {b->width, b->height, 1}};
        vkCmdCopyImage(cb, b->image, VK_IMAGE_LAYOUT_GENERAL, input, VK_IMAGE_LAYOUT_GENERAL, 1, &region);
    } else {
        VkImageBlit region = {.srcSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1},
            .srcOffsets = {{0, 0, 0}, {(int32_t)b->width, (int32_t)b->height, 1}},
            .dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1},
            .dstOffsets = {{0, 0, 0}, {(int32_t)b->width, (int32_t)b->height, 1}}};
        vkCmdBlitImage(cb, b->image, VK_IMAGE_LAYOUT_GENERAL, input, VK_IMAGE_LAYOUT_GENERAL, 1, &region, VK_FILTER_NEAREST);
    }
    if (generations) lsfg_chain_shared(F.chain, cb, count);
    else if (plan.warm) lsfg_chain_prime(F.chain, cb, count);
    for (size_t g = 0; g < generations; g++) lsfg_chain_generate(F.chain, cb, count, generations, g);
    vk_full_barrier(cb);
    if (!generations) {
        status("Warming up / waiting for a steady frame rate");
        return 0;
    }
    *output = &F.output[0];
    *hold = period / 2;
    F.budget.generated = true;
    status("Generating: LSFG 2x (whole frame)");
    return 1;
}
#endif
#endif
