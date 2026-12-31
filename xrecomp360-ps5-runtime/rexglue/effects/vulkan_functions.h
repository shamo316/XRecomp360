// SPDX-License-Identifier: GPL-3.0-or-later
// The Vulkan functions of the picture effects. The graphics driver is part of the PS5 program, so names of its own functions must not come up twice.
// Here they are pointers in the namespace of the effects, and LoadVulkan asks the driver for them.
#pragma once
#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES
#endif
#include <vulkan/vulkan_core.h>

#define EFFECTS_INSTANCE_FUNCTIONS(X) \
  X(vkGetDeviceProcAddr) X(vkGetPhysicalDeviceFormatProperties) X(vkGetPhysicalDeviceMemoryProperties) X(vkGetPhysicalDeviceProperties2)
#define EFFECTS_DEVICE_FUNCTIONS(X)                                                                                                                      \
  X(vkAllocateDescriptorSets) X(vkAllocateMemory) X(vkBindBufferMemory) X(vkBindImageMemory) X(vkCmdBeginRenderPass) X(vkCmdBindDescriptorSets)            \
  X(vkCmdBindPipeline) X(vkCmdClearColorImage) X(vkCmdCopyBufferToImage) X(vkCmdCopyImageToBuffer) X(vkCmdDispatch) X(vkCmdDraw) X(vkCmdEndRenderPass)     \
  X(vkCmdPipelineBarrier) X(vkCmdPushConstants) X(vkCmdResetQueryPool) X(vkCmdSetScissor) X(vkCmdSetViewport) X(vkCmdUpdateBuffer) X(vkCmdWriteTimestamp)  \
  X(vkCreateBuffer) X(vkCreateComputePipelines) X(vkCreateDescriptorPool) X(vkCreateDescriptorSetLayout) X(vkCreateFramebuffer)                            \
  X(vkCreateGraphicsPipelines) X(vkCreateImage) X(vkCreateImageView) X(vkCreatePipelineLayout) X(vkCreateQueryPool) X(vkCreateRenderPass)                  \
  X(vkCreateSampler) X(vkCreateShaderModule) X(vkDestroyBuffer) X(vkDestroyDescriptorPool) X(vkDestroyDescriptorSetLayout) X(vkDestroyFramebuffer)         \
  X(vkDestroyImage) X(vkDestroyImageView) X(vkDestroyPipeline) X(vkDestroyPipelineLayout) X(vkDestroyQueryPool) X(vkDestroyRenderPass)                     \
  X(vkDestroySampler) X(vkDestroyShaderModule) X(vkFreeMemory) X(vkGetBufferMemoryRequirements) X(vkGetImageMemoryRequirements) X(vkGetQueryPoolResults)   \
  X(vkMapMemory) X(vkResetDescriptorPool) X(vkUnmapMemory) X(vkUpdateDescriptorSets)

namespace PS5ComputeFX {
#define X(name) extern PFN_##name name;
EFFECTS_INSTANCE_FUNCTIONS(X)
EFFECTS_DEVICE_FUNCTIONS(X)
#undef X
/// The name of a function that the driver does not have, or null.
const char* LoadVulkan(PFN_vkGetInstanceProcAddr get, VkInstance instance, VkDevice device);
}  // namespace PS5ComputeFX
