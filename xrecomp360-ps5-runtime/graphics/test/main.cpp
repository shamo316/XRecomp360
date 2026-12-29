// SPDX-License-Identifier: GPL-3.0-or-later
// PS5 RecompForge graphics test: starts the Vulkan driver of PS5_Mesa, lets the graphics processor fill memory and draw a
// triangle that the program checks itself, and then shows a turning triangle on the screen. No game data.
#include <atomic>
#include <chrono>
#include <cmath>
#include <thread>
#include <vector>

#include <fcntl.h>
#include <pthread.h>
#include <sys/stat.h>

#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include "support.h"
#include "triangle_frag.h"
#include "triangle_vert.h"

extern "C" PFN_vkVoidFunction vk_icdGetInstanceProcAddr(VkInstance instance, const char* name);
#ifdef __PROSPERO__
extern "C" int sceSystemServiceHideSplashScreen(void);
#define DATA_FOLDER "/data/recompforge/graphics"
constexpr bool kHasScreen = true;
#else  // ../test-on-linux.sh. The driver's model of the console draws nothing but has a screen; the software renderer is the opposite.
const bool kHasScreen = std::getenv("HAS_SCREEN") != nullptr;
#define DATA_FOLDER "/tmp/recompforge-graphics"
#endif

namespace {

using namespace std::chrono_literals;
constexpr uint64_t kSecond = 1'000'000'000;

VkInstance instance;
VkPhysicalDevice physical;
VkDevice device;
VkQueue queue;
uint32_t family;
VkCommandPool pool;
VkPhysicalDeviceMemoryProperties memory_types;
std::atomic<bool> finished;

#define FUNCTIONS(X)                                                                                                                     \
  X(CreateInstance) X(EnumeratePhysicalDevices) X(GetPhysicalDeviceProperties) X(GetPhysicalDeviceMemoryProperties)                      \
  X(GetPhysicalDeviceQueueFamilyProperties) X(CreateDevice) X(GetDeviceQueue) X(CreateCommandPool) X(AllocateCommandBuffers)             \
  X(BeginCommandBuffer) X(EndCommandBuffer) X(ResetCommandBuffer) X(QueueSubmit) X(CreateFence) X(WaitForFences) X(ResetFences)          \
  X(CreateBuffer) X(GetBufferMemoryRequirements) X(AllocateMemory) X(BindBufferMemory) X(MapMemory) X(InvalidateMappedMemoryRanges)      \
  X(CmdFillBuffer) X(CmdPipelineBarrier) X(CreateImage) X(GetImageMemoryRequirements) X(BindImageMemory) X(CreateImageView)              \
  X(CreateShaderModule) X(CreatePipelineLayout) X(CreateGraphicsPipelines) X(CmdBeginRendering) X(CmdEndRendering) X(CmdBindPipeline)    \
  X(CmdPushConstants) X(CmdSetViewport) X(CmdSetScissor) X(CmdDraw) X(CmdCopyImageToBuffer) X(CreateSemaphore) X(DeviceWaitIdle)         \
  X(GetPhysicalDeviceDisplayPropertiesKHR) X(GetDisplayModePropertiesKHR) X(CreateDisplayPlaneSurfaceKHR)                                \
  X(GetPhysicalDeviceSurfaceSupportKHR) X(CreateSwapchainKHR) X(GetSwapchainImagesKHR) X(AcquireNextImageKHR) X(QueuePresentKHR)
#define DECLARE(name) PFN_vk##name vk##name;
FUNCTIONS(DECLARE)

bool LoadFunctions() {
  bool all = true;
#define LOAD(name)                                                                                    \
  if (!vk##name) vk##name = reinterpret_cast<PFN_vk##name>(vk_icdGetInstanceProcAddr(instance, "vk" #name)); \
  if (!vk##name && instance && kHasScreen) Say("  missing function vk" #name), all = false;
  FUNCTIONS(LOAD)
  return all;
}

bool Good(VkResult result, const char* what) {
  if (result == VK_SUCCESS || result == VK_SUBOPTIMAL_KHR) return true;
  return Check(false, "%s gave error %d", what, result);
}

uint32_t FindMemory(uint32_t allowed, VkMemoryPropertyFlags wanted) {
  for (uint32_t i = 0; i < memory_types.memoryTypeCount; ++i) {
    if (allowed >> i & 1 && (memory_types.memoryTypes[i].propertyFlags & wanted) == wanted) return i;
  }
  return 0;
}

VkDeviceMemory Allocate(const VkMemoryRequirements& needs, VkMemoryPropertyFlags wanted) {
  const VkMemoryAllocateInfo info{.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = needs.size, .memoryTypeIndex = FindMemory(needs.memoryTypeBits, wanted)};
  VkDeviceMemory memory = VK_NULL_HANDLE;
  Good(vkAllocateMemory(device, &info, nullptr, &memory), "vkAllocateMemory");
  return memory;
}

struct Readable {
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  uint32_t* data = nullptr;
  void Refresh() const {
    const VkMappedMemoryRange range{.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE, .memory = memory, .size = VK_WHOLE_SIZE};
    vkInvalidateMappedMemoryRanges(device, 1, &range);
  }
};

Readable MakeReadable(VkDeviceSize size) {
  Readable made;
  const VkBufferCreateInfo info{.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = size, .usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT};
  if (!Good(vkCreateBuffer(device, &info, nullptr, &made.buffer), "vkCreateBuffer")) return made;
  VkMemoryRequirements needs;
  vkGetBufferMemoryRequirements(device, made.buffer, &needs);
  made.memory = Allocate(needs, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT);
  if (!made.memory || !Good(vkBindBufferMemory(device, made.buffer, made.memory, 0), "vkBindBufferMemory")) return made;
  void* data = nullptr;
  if (Good(vkMapMemory(device, made.memory, 0, VK_WHOLE_SIZE, 0, &data), "vkMapMemory")) made.data = static_cast<uint32_t*>(data);
  return made;
}

VkCommandBuffer NewCommands() {
  const VkCommandBufferAllocateInfo info{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1};
  VkCommandBuffer commands = VK_NULL_HANDLE;
  Good(vkAllocateCommandBuffers(device, &info, &commands), "vkAllocateCommandBuffers");
  return commands;
}

void Begin(VkCommandBuffer commands) {
  const VkCommandBufferBeginInfo info{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
  vkBeginCommandBuffer(commands, &info);
}

VkFence NewFence(bool signaled) {
  const VkFenceCreateInfo info{.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = signaled ? VkFenceCreateFlags{VK_FENCE_CREATE_SIGNALED_BIT} : 0};
  VkFence fence = VK_NULL_HANDLE;
  vkCreateFence(device, &info, nullptr, &fence);
  return fence;
}

bool RunAndWait(VkCommandBuffer commands) {
  vkEndCommandBuffer(commands);
  VkFence fence = NewFence(false);
  const VkSubmitInfo submit{.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &commands};
  return Good(vkQueueSubmit(queue, 1, &submit, fence), "vkQueueSubmit") && Good(vkWaitForFences(device, 1, &fence, VK_TRUE, 5 * kSecond), "waiting 5 s for the graphics processor");
}

void Barrier(VkCommandBuffer commands, VkImage image, VkImageLayout from, VkImageLayout to, VkPipelineStageFlags before, VkAccessFlags written, VkPipelineStageFlags after, VkAccessFlags used) {
  const VkImageMemoryBarrier barrier{.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = written, .dstAccessMask = used, .oldLayout = from, .newLayout = to,
                                     .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .image = image,
                                     .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  vkCmdPipelineBarrier(commands, before, after, 0, 0, nullptr, 0, nullptr, 1, &barrier);
}

void ForHost(VkCommandBuffer commands) {
  const VkMemoryBarrier barrier{.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT, .dstAccessMask = VK_ACCESS_HOST_READ_BIT};
  vkCmdPipelineBarrier(commands, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &barrier, 0, nullptr, 0, nullptr);
}

VkImageView NewView(VkImage image, VkFormat format) {
  const VkImageViewCreateInfo info{.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
                                   .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  VkImageView view = VK_NULL_HANDLE;
  Good(vkCreateImageView(device, &info, nullptr, &view), "vkCreateImageView");
  return view;
}

// ---- Steps

#ifdef __PROSPERO__
extern "C" int64_t sceKernelGetDirectMemorySize(void);
extern "C" int32_t sceKernelAllocateDirectMemory(int64_t, int64_t, size_t, size_t, int32_t, int64_t*);
extern "C" int32_t sceKernelMapDirectMemory(void**, size_t, int32_t, int32_t, int64_t, size_t);

/// The driver needs some memory between 0x200000000 and 0x300000000, where the system puts a view that asks for no place.
void CheckPlace() {
  Say("Now: where the system puts shared memory");
  constexpr size_t kSize = 2 << 20;
  int64_t physical = -1;
  const int64_t pool = sceKernelGetDirectMemorySize();
  Say("  shared memory: %lld MB", (long long)(pool >> 20));
  int32_t result = sceKernelAllocateDirectMemory(0, pool, kSize, kSize, 12, &physical);
  if (!Check(result == 0, "2 MB of shared memory (0x%08x)", unsigned(result))) return;
  void* place = nullptr;
  result = sceKernelMapDirectMemory(&place, kSize, 0x33, 0, physical, kSize);
  Check(result == 0 && uintptr_t(place) >> 32 == 2, "it is at %p (0x%08x)", place, unsigned(result));
}
#endif

bool StartDriver() {
  Say("Now: starting the driver");
  LoadFunctions();
  const char* instance_extensions[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_DISPLAY_EXTENSION_NAME};
  const VkApplicationInfo app{.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "RecompForge graphics test", .apiVersion = VK_API_VERSION_1_3};
  const VkInstanceCreateInfo info{.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app, .enabledExtensionCount = kHasScreen ? 2u : 0u, .ppEnabledExtensionNames = instance_extensions};
  if (!vkCreateInstance || !Good(vkCreateInstance(&info, nullptr, &instance), "vkCreateInstance") || !LoadFunctions()) return false;
  uint32_t count = 1;
  if (!Good(vkEnumeratePhysicalDevices(instance, &count, &physical), "vkEnumeratePhysicalDevices") || !Check(count == 1, "%u graphics processor found", count)) return false;
  VkPhysicalDeviceProperties properties;
  vkGetPhysicalDeviceProperties(physical, &properties);
  Say("  %s, Vulkan %u.%u.%u", properties.deviceName, VK_API_VERSION_MAJOR(properties.apiVersion), VK_API_VERSION_MINOR(properties.apiVersion), VK_API_VERSION_PATCH(properties.apiVersion));
  vkGetPhysicalDeviceMemoryProperties(physical, &memory_types);
  for (uint32_t i = 0; i < memory_types.memoryHeapCount; ++i) Say("  memory %u: %llu MB", i, (unsigned long long)(memory_types.memoryHeaps[i].size >> 20));

  uint32_t families = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, nullptr);
  std::vector<VkQueueFamilyProperties> found(families);
  vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, found.data());
  while (family < families && !(found[family].queueFlags & VK_QUEUE_GRAPHICS_BIT)) ++family;
  if (!Check(family < families, "a queue that can draw")) return false;
  const float priority = 1;
  const VkDeviceQueueCreateInfo queue_info{.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &priority};
  const char* extension = VK_KHR_SWAPCHAIN_EXTENSION_NAME;
  VkPhysicalDeviceVulkan13Features features{.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES, .dynamicRendering = VK_TRUE};
  const VkDeviceCreateInfo device_info{.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .pNext = &features, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue_info,
                                       .enabledExtensionCount = kHasScreen ? 1u : 0u, .ppEnabledExtensionNames = &extension};
  if (!Good(vkCreateDevice(physical, &device_info, nullptr, &device), "vkCreateDevice")) return false;
  vkGetDeviceQueue(device, family, 0, &queue);
  const VkCommandPoolCreateInfo pool_info{.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = family};
  return Check(vkCreateCommandPool(device, &pool_info, nullptr, &pool) == VK_SUCCESS, "the driver made a device");
}

bool FillMemory() {
  Say("Now: the graphics processor fills 4 MB");
  constexpr uint32_t kWords = 1 << 20;
  const Readable target = MakeReadable(kWords * 4);
  if (!target.data) return false;
  std::memset(target.data, 0, kWords * 4);
  VkCommandBuffer commands = NewCommands();
  Begin(commands);
  vkCmdFillBuffer(commands, target.buffer, 0, VK_WHOLE_SIZE, 0x12345678);
  ForHost(commands);
  if (!RunAndWait(commands)) return false;
  target.Refresh();
  uint32_t right = 0;
  for (uint32_t i = 0; i < kWords; ++i) right += target.data[i] == 0x12345678;
  return Check(right == kWords, "%u of %u words are right", right, kWords);
}

VkPipelineLayout layout;
VkPipeline NewPipeline(VkFormat format) {
  const auto module = [](const uint32_t* code, size_t size) {
    const VkShaderModuleCreateInfo info{.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = size, .pCode = code};
    VkShaderModule made = VK_NULL_HANDLE;
    vkCreateShaderModule(device, &info, nullptr, &made);
    return made;
  };
  if (!layout) {
    const VkPushConstantRange range{VK_SHADER_STAGE_VERTEX_BIT, 0, 8};
    const VkPipelineLayoutCreateInfo info{.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .pushConstantRangeCount = 1, .pPushConstantRanges = &range};
    vkCreatePipelineLayout(device, &info, nullptr, &layout);
  }
  const VkPipelineShaderStageCreateInfo stages[] = {
      {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = module(triangle_vert, sizeof triangle_vert), .pName = "main"},
      {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = module(triangle_frag, sizeof triangle_frag), .pName = "main"}};
  const VkPipelineVertexInputStateCreateInfo vertices{.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
  const VkPipelineInputAssemblyStateCreateInfo assembly{.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST};
  const VkPipelineViewportStateCreateInfo viewport{.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1};
  const VkPipelineRasterizationStateCreateInfo raster{.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .lineWidth = 1};
  const VkPipelineMultisampleStateCreateInfo samples{.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = VK_SAMPLE_COUNT_1_BIT};
  const VkPipelineColorBlendAttachmentState attachment{.colorWriteMask = 0xF};
  const VkPipelineColorBlendStateCreateInfo blend{.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1, .pAttachments = &attachment};
  const VkDynamicState states[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR};
  const VkPipelineDynamicStateCreateInfo dynamic{.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = 2, .pDynamicStates = states};
  const VkPipelineRenderingCreateInfo rendering{.sType = VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO, .colorAttachmentCount = 1, .pColorAttachmentFormats = &format};
  const VkGraphicsPipelineCreateInfo info{.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, .pNext = &rendering, .stageCount = 2, .pStages = stages, .pVertexInputState = &vertices,
                                          .pInputAssemblyState = &assembly, .pViewportState = &viewport, .pRasterizationState = &raster, .pMultisampleState = &samples,
                                          .pColorBlendState = &blend, .pDynamicState = &dynamic, .layout = layout};
  VkPipeline made = VK_NULL_HANDLE;
  const auto start = std::chrono::steady_clock::now();
  if (Good(vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &info, nullptr, &made), "vkCreateGraphicsPipelines")) {
    Say("  shaders compiled in %.1f ms", std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count());
  }
  return made;
}

void Draw(VkCommandBuffer commands, VkPipeline pipeline, VkImageView view, VkExtent2D size, float angle) {
  const VkRenderingAttachmentInfo target{.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO, .imageView = view, .imageLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                                         .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE, .clearValue = {.color = {.float32 = {0.2f, 0.2f, 0.2f, 1}}}};
  const VkRenderingInfo info{.sType = VK_STRUCTURE_TYPE_RENDERING_INFO, .renderArea = {{0, 0}, size}, .layerCount = 1, .colorAttachmentCount = 1, .pColorAttachments = &target};
  vkCmdBeginRendering(commands, &info);
  vkCmdBindPipeline(commands, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
  const VkViewport viewport{0, 0, float(size.width), float(size.height), 0, 1};
  const VkRect2D scissor{{0, 0}, size};
  vkCmdSetViewport(commands, 0, 1, &viewport);
  vkCmdSetScissor(commands, 0, 1, &scissor);
  const float values[2] = {angle, float(size.width) / float(size.height)};
  vkCmdPushConstants(commands, layout, VK_SHADER_STAGE_VERTEX_BIT, 0, sizeof values, values);
  vkCmdDraw(commands, 3, 1, 0, 0);
  vkCmdEndRendering(commands);
}

bool DrawInMemory() {
  Say("Now: a triangle in memory, 256 x 256");
  constexpr uint32_t kSize = 256;
  const VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
  const VkImageCreateInfo info{.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {kSize, kSize, 1}, .mipLevels = 1, .arrayLayers = 1,
                               .samples = VK_SAMPLE_COUNT_1_BIT, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT};
  VkImage image = VK_NULL_HANDLE;
  if (!Good(vkCreateImage(device, &info, nullptr, &image), "vkCreateImage")) return false;
  VkMemoryRequirements needs;
  vkGetImageMemoryRequirements(device, image, &needs);
  if (!Good(vkBindImageMemory(device, image, Allocate(needs, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT), 0), "vkBindImageMemory")) return false;
  VkImageView view = NewView(image, format);
  VkPipeline pipeline = NewPipeline(format);
  const Readable pixels = MakeReadable(kSize * kSize * 4);
  if (!view || !pipeline || !pixels.data) return false;
  VkCommandBuffer commands = NewCommands();
  Begin(commands);
  Barrier(commands, image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
  Draw(commands, pipeline, view, {kSize, kSize}, 0);
  Barrier(commands, image, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  const VkBufferImageCopy copy{.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, .imageExtent = {kSize, kSize, 1}};
  vkCmdCopyImageToBuffer(commands, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, pixels.buffer, 1, &copy);
  ForHost(commands);
  if (!RunAndWait(commands)) return false;
  pixels.Refresh();
  const auto at = [&](int x, int y) { return pixels.data[y * int(kSize) + x]; };
  const auto part = [](uint32_t pixel, int which) { return int(pixel >> which * 8 & 0xFF); };
  // Red is at the top, green at the right, blue at the left, and the middle has a third of each.
  const uint32_t corner = at(2, 2), middle = at(128, 128), top = at(128, 34), right = at(208, 176), left = at(48, 176);
  Say("  corner %08x, middle %08x, top %08x, right %08x, left %08x", corner, middle, top, right, left);
  int drawn = 0;
  for (uint32_t i = 0; i < kSize * kSize; ++i) drawn += pixels.data[i] != corner;
  Check(corner == 0xFF333333, "the background is grey");
  Check(std::abs(part(middle, 0) - 85) < 8 && std::abs(part(middle, 1) - 85) < 8 && std::abs(part(middle, 2) - 85) < 8, "the middle mixes the three colours");
  Check(part(top, 0) > 200 && part(right, 1) > 200 && part(left, 2) > 200, "each corner has its colour");
  // An equal-sided triangle in a circle of 0.8 * 128 pixels covers 13622 pixels.
  return Check(std::abs(drawn - 13622) < 300, "the triangle covers %d pixels, 13622 expected", drawn);
}

bool ShowOnScreen() {
  constexpr int kSeconds = 20;
  Say("Now: a turning triangle on the screen, %d seconds", kSeconds);
#ifdef __PROSPERO__
  Say("  hiding the start picture: 0x%08x", unsigned(sceSystemServiceHideSplashScreen()));
#endif
  uint32_t count = 1;
  VkDisplayPropertiesKHR display;
  if (!Good(vkGetPhysicalDeviceDisplayPropertiesKHR(physical, &count, &display), "vkGetPhysicalDeviceDisplayPropertiesKHR") || !count) return Check(false, "a screen");
  std::vector<VkDisplayModePropertiesKHR> modes(16);
  count = uint32_t(modes.size());
  vkGetDisplayModePropertiesKHR(physical, display.display, &count, modes.data());
  modes.resize(count);
  const VkDisplayModePropertiesKHR* mode = nullptr;
  for (const auto& one : modes) {
    Say("  the driver offers %u x %u at %.2f Hz", one.parameters.visibleRegion.width, one.parameters.visibleRegion.height, one.parameters.refreshRate / 1000.0);
    if (!mode || one.parameters.visibleRegion.height == 1080) mode = &one;
  }
  if (!Check(mode != nullptr, "a screen size")) return false;
  const VkExtent2D size = mode->parameters.visibleRegion;
  const VkDisplaySurfaceCreateInfoKHR surface_info{.sType = VK_STRUCTURE_TYPE_DISPLAY_SURFACE_CREATE_INFO_KHR, .displayMode = mode->displayMode, .transform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR,
                                                   .globalAlpha = 1, .alphaMode = VK_DISPLAY_PLANE_ALPHA_OPAQUE_BIT_KHR, .imageExtent = size};
  VkSurfaceKHR surface = VK_NULL_HANDLE;
  if (!Good(vkCreateDisplayPlaneSurfaceKHR(instance, &surface_info, nullptr, &surface), "vkCreateDisplayPlaneSurfaceKHR")) return false;
  VkBool32 supported = VK_FALSE;
  vkGetPhysicalDeviceSurfaceSupportKHR(physical, family, surface, &supported);
  const VkFormat format = VK_FORMAT_B8G8R8A8_UNORM;
  const VkSwapchainCreateInfoKHR chain_info{.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR, .surface = surface, .minImageCount = 3, .imageFormat = format, .imageColorSpace = VK_COLOR_SPACE_SRGB_NONLINEAR_KHR,
                                            .imageExtent = size, .imageArrayLayers = 1, .imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT, .preTransform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR,
                                            .compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR, .presentMode = VK_PRESENT_MODE_FIFO_KHR, .clipped = VK_TRUE};
  VkSwapchainKHR chain = VK_NULL_HANDLE;
  if (!Check(supported && Good(vkCreateSwapchainKHR(device, &chain_info, nullptr, &chain), "vkCreateSwapchainKHR"), "the screen was opened at %u x %u", size.width, size.height)) return false;
  vkGetSwapchainImagesKHR(device, chain, &count, nullptr);
  std::vector<VkImage> images(count);
  vkGetSwapchainImagesKHR(device, chain, &count, images.data());
  std::vector<VkImageView> views;
  std::vector<VkSemaphore> drawn;
  const VkSemaphoreCreateInfo semaphore_info{.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
  const auto new_semaphore = [&] { VkSemaphore made = VK_NULL_HANDLE; vkCreateSemaphore(device, &semaphore_info, nullptr, &made); return made; };
  for (VkImage image : images) views.push_back(NewView(image, format)), drawn.push_back(new_semaphore());
  VkPipeline pipeline = NewPipeline(format);
  if (!pipeline) return false;
  struct Frame { VkCommandBuffer commands; VkFence done; VkSemaphore ready; } frames[2];
  for (Frame& frame : frames) frame = {NewCommands(), NewFence(true), new_semaphore()};

  const auto start = std::chrono::steady_clock::now();
  const auto seconds = [&] { return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count(); };
  uint32_t shown = 0;
  double longest = 0, last = 0;
  while (seconds() < kSeconds) {
    Frame& frame = frames[shown % 2];
    if (!Good(vkWaitForFences(device, 1, &frame.done, VK_TRUE, 5 * kSecond), "waiting 5 s for a picture")) break;
    uint32_t index = 0;
    if (!Good(vkAcquireNextImageKHR(device, chain, 5 * kSecond, frame.ready, VK_NULL_HANDLE, &index), "vkAcquireNextImageKHR")) break;
    vkResetFences(device, 1, &frame.done);
    vkResetCommandBuffer(frame.commands, 0);
    Begin(frame.commands);
    Barrier(frame.commands, images[index], VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
    Draw(frame.commands, pipeline, views[index], size, float(std::fmod(seconds() * 1.5, 6.283185307)));
    Barrier(frame.commands, images[index], VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0);
    vkEndCommandBuffer(frame.commands);
    const VkPipelineStageFlags stage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    const VkSubmitInfo submit{.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .waitSemaphoreCount = 1, .pWaitSemaphores = &frame.ready, .pWaitDstStageMask = &stage, .commandBufferCount = 1,
                              .pCommandBuffers = &frame.commands, .signalSemaphoreCount = 1, .pSignalSemaphores = &drawn[index]};
    if (!Good(vkQueueSubmit(queue, 1, &submit, frame.done), "vkQueueSubmit")) break;
    const VkPresentInfoKHR present{.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR, .waitSemaphoreCount = 1, .pWaitSemaphores = &drawn[index], .swapchainCount = 1, .pSwapchains = &chain, .pImageIndices = &index};
    if (!Good(vkQueuePresentKHR(queue, &present), "vkQueuePresentKHR")) break;
    ++shown;
    const double now = seconds();
    if (shown > 5) longest = std::fmax(longest, now - last);
    last = now;
  }
  const double rate = shown / seconds();
  vkDeviceWaitIdle(device);
  return Check(rate > 55, "%u pictures, %.1f a second, longest step %.1f ms", shown, rate, longest * 1000);
}

void* RunAll(void*) {
#ifdef __PROSPERO__
  CheckPlace();
#endif
#ifdef __PROSPERO__
  if (StartDriver() && FillMemory() && DrawInMemory()) ShowOnScreen();
#else
  if (StartDriver()) FillMemory(), DrawInMemory(), kHasScreen && ShowOnScreen();
#endif
  return nullptr;
}

/// Opens test.log in the first folder that can be written. The driver reports on stderr, which goes to the same place.
const char* OpenLog() {
#ifdef INSTALLED_APP
  // An app sees its own folder as /app0, and /download0 is a folder that the system keeps for it.
  for (const char* folder : {"/app0", "/download0", "/data"}) {
#else
  mkdir("/data/recompforge", 0777);
  mkdir(DATA_FOLDER, 0777);
  dup2(1, 2);
  for (const char* folder : {DATA_FOLDER}) {
#endif
    char path[100];
    std::snprintf(path, sizeof path, "%s/test.log", folder);
    log_file = std::fopen(path, "w");
    if (!log_file) continue;
#ifdef INSTALLED_APP
    std::fclose(log_file);
    log_file = std::fopen(path, "a");  // two writers, each adding at the end
    const int errors = open(path, O_WRONLY | O_APPEND);
    if (errors >= 0) dup2(errors, 2), dup2(errors, 1);
#endif
    return folder;
  }
  return nullptr;
}

}  // namespace

int main() {
  const char* folder = OpenLog();
  Say("PS5 RecompForge graphics test, build " BUILD_ID ", RADV from PS5_Mesa " MESA_ID);
  Notify(folder ? "RecompForge graphics test " BUILD_ID " started" : "RecompForge graphics test " BUILD_ID " started, but it cannot write a log");
  WatchForCrashes();
  std::thread limit([] {
    for (int i = 0; i < 900 && !finished; ++i) std::this_thread::sleep_for(100ms);
    if (finished) return;
    Say("RESULT stopped after 90 seconds, %d passed, %d FAILED", passed, failed);
    Notify("RecompForge graphics test: stopped after 90 seconds, see test.log");
    EndNow();
  });
  // The shader compiler needs a deep stack.
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstacksize(&attributes, size_t{16} << 20);
  pthread_t thread;
  if (Check(pthread_create(&thread, &attributes, RunAll, nullptr) == 0, "a thread with a 16 MB stack")) pthread_join(thread, nullptr);
  finished = true;
  limit.join();
  Say("RESULT %d passed, %d FAILED", passed, failed);
  char result[100];
  std::snprintf(result, sizeof result, "RecompForge graphics test: %d passed, %d FAILED", passed, failed);
  Notify(result);
  if (log_file) std::fclose(log_file);
  log_file = nullptr;
  return failed ? 1 : 0;
}
