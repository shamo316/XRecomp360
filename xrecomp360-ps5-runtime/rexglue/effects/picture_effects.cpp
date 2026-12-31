// SPDX-License-Identifier: GPL-3.0-or-later
#include "picture_effects.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <deque>
#include <memory>
#include <vector>

#include "gpu/xenos/host/vulkan/picture_effects.h"

#include "AreaTex.h"
#include "SearchTex.h"
#include "effect_images.h"
#include "frame_makers.h"
#include "effect_spirv.inc"

namespace PS5ComputeFX {
#define X(name) PFN_##name name = nullptr;
EFFECTS_INSTANCE_FUNCTIONS(X)
EFFECTS_DEVICE_FUNCTIONS(X)
#undef X
const char* LoadVulkan(PFN_vkGetInstanceProcAddr get, VkInstance instance, VkDevice device) {
#define X(name)                                                                \
  name = reinterpret_cast<PFN_##name>(get(instance, #name));                   \
  if (!name) return #name;
  EFFECTS_INSTANCE_FUNCTIONS(X)
#undef X
#define X(name)                                                                \
  name = reinterpret_cast<PFN_##name>(vkGetDeviceProcAddr(device, #name));     \
  if (!name) return #name;
  EFFECTS_DEVICE_FUNCTIONS(X)
#undef X
  return nullptr;
}

namespace {

using Input = rex::gpu::vulkan::PictureEffectInput;
static_assert(kSlots == rex::gpu::vulkan::PictureEffects::kMostSubmissions);

/// The passes that draw a triangle over the whole picture: the three of SMAA, and the one that only copies.
class Passes : public Base {
 public:
  enum Pass { kCopy, kEdge, kWeight, kBlend, kPasses };

  bool Create() {
    VkSamplerCreateInfo sampler{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
    sampler.addressModeU = sampler.addressModeV = sampler.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    if (vkCreateSampler(device, &sampler, nullptr, &nearest_) != VK_SUCCESS) return false;
    sampler.magFilter = sampler.minFilter = VK_FILTER_LINEAR;
    if (vkCreateSampler(device, &sampler, nullptr, &linear_) != VK_SUCCESS) return false;
    VkDescriptorSetLayoutBinding bindings[3];
    for (uint32_t i = 0; i < 3; ++i) bindings[i] = {i, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_FRAGMENT_BIT, nullptr};
    VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    set.bindingCount = 3;
    set.pBindings = bindings;
    if (vkCreateDescriptorSetLayout(device, &set, nullptr, &set_layout_) != VK_SUCCESS) return false;
    const VkPushConstantRange range{VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, 16};
    VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    layout.setLayoutCount = 1;
    layout.pSetLayouts = &set_layout_;
    layout.pushConstantRangeCount = 1;
    layout.pPushConstantRanges = &range;
    if (vkCreatePipelineLayout(device, &layout, nullptr, &layout_) != VK_SUCCESS) return false;
    const VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 3 * 3 * kSlots};
    VkDescriptorPoolCreateInfo pool{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    pool.maxSets = 3 * kSlots;
    pool.poolSizeCount = 1;
    pool.pPoolSizes = &size;
    if (vkCreateDescriptorPool(device, &pool, nullptr, &pool_) != VK_SUCCESS) return false;
    for (auto& slot : sets_) {
      for (VkDescriptorSet& one : slot) {
        VkDescriptorSetAllocateInfo info{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, nullptr, pool_, 1, &set_layout_};
        if (vkAllocateDescriptorSets(device, &info, &one) != VK_SUCCESS) return false;
      }
    }
    const VkFormat formats[] = {kPicture, kEdges, kWeights};
    for (int i = 0; i < 3; ++i) {
      if (!MakeRenderPass(device, formats[i], VK_ATTACHMENT_LOAD_OP_CLEAR, targets_[i])) return false;  // the shader for the edges leaves out what is none
    }
#define CODE(name) k_##name, sizeof k_##name
    const auto make = [&](Pass pass, auto... code) { return MakePipeline(device, layout_, Target(pass), code..., pipelines_[pass]); };
    return make(kCopy, CODE(copy_vert), CODE(copy_frag)) && make(kEdge, CODE(smaa_edge_vert), CODE(smaa_edge_frag)) &&
           make(kWeight, CODE(smaa_weight_vert), CODE(smaa_weight_frag)) && make(kBlend, CODE(smaa_blend_vert), CODE(smaa_blend_frag)) && MakeTables();
#undef CODE
  }

  void Destroy() {
    for (VkPipeline& one : pipelines_) if (one) vkDestroyPipeline(device, std::exchange(one, VK_NULL_HANDLE), nullptr);
    for (VkRenderPass& one : targets_) if (one) vkDestroyRenderPass(device, std::exchange(one, VK_NULL_HANDLE), nullptr);
    if (layout_) vkDestroyPipelineLayout(device, std::exchange(layout_, VK_NULL_HANDLE), nullptr);
    if (pool_) vkDestroyDescriptorPool(device, std::exchange(pool_, VK_NULL_HANDLE), nullptr);
    if (set_layout_) vkDestroyDescriptorSetLayout(device, std::exchange(set_layout_, VK_NULL_HANDLE), nullptr);
    if (nearest_) vkDestroySampler(device, std::exchange(nearest_, VK_NULL_HANDLE), nullptr);
    if (linear_) vkDestroySampler(device, std::exchange(linear_, VK_NULL_HANDLE), nullptr);
    Drop(area_), Drop(search_);
    if (upload_) vkDestroyBuffer(device, std::exchange(upload_, VK_NULL_HANDLE), nullptr);
    if (upload_memory_) vkFreeMemory(device, std::exchange(upload_memory_, VK_NULL_HANDLE), nullptr);
    has_tables_ = false;
  }

  VkRenderPass Target(Pass pass) const { return targets_[pass == kEdge ? 1 : pass == kWeight ? 2 : 0]; }

  /// Puts SMAA's two tables into their images, once.
  void Upload(VkCommandBuffer commands) {
    if (std::exchange(has_tables_, true)) return;
    const auto copy = [&](const Image& image, VkDeviceSize from, uint32_t width, uint32_t height) {
      Move(commands, image.image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
      VkBufferImageCopy region{};
      region.bufferOffset = from;
      region.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
      region.imageExtent = {width, height, 1};
      vkCmdCopyBufferToImage(commands, upload_, image.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
      Move(commands, image.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
           VK_ACCESS_SHADER_READ_BIT);
    };
    copy(area_, 0, AREATEX_WIDTH, AREATEX_HEIGHT);
    copy(search_, AREATEX_SIZE, SEARCHTEX_WIDTH, SEARCHTEX_HEIGHT);
  }

  void Draw(VkCommandBuffer commands, uint32_t slot, Pass pass, VkFramebuffer into, uint32_t width, uint32_t height, VkImageView first, VkImageView second = VK_NULL_HANDLE) {
    // The bindings that a pass does not use still get something that exists.
    VkDescriptorImageInfo images[3];
    for (auto& one : images) one = {linear_, first, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
    if (pass == kCopy) images[0].sampler = nearest_;
    if (pass == kWeight) images[1].imageView = area_.view, images[2] = {nearest_, search_.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
    if (pass == kBlend) images[1].imageView = second;
    const VkDescriptorSet set = sets_[slot][pass == kCopy ? 0 : pass - 1];
    VkWriteDescriptorSet writes[3];
    for (uint32_t i = 0; i < 3; ++i) {
      writes[i] = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
      writes[i].dstSet = set;
      writes[i].dstBinding = i;
      writes[i].descriptorCount = 1;
      writes[i].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
      writes[i].pImageInfo = &images[i];
    }
    vkUpdateDescriptorSets(device, 3, writes, 0, nullptr);
    const VkClearValue clear{};
    VkRenderPassBeginInfo begin{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    begin.renderPass = Target(pass);
    begin.framebuffer = into;
    begin.renderArea.extent = {width, height};
    begin.clearValueCount = 1;
    begin.pClearValues = &clear;
    vkCmdBeginRenderPass(commands, &begin, VK_SUBPASS_CONTENTS_INLINE);
    const VkViewport viewport{0, 0, float(width), float(height), 0, 1};
    const float metrics[] = {1.0f / float(width), 1.0f / float(height), float(width), float(height)};
    vkCmdSetViewport(commands, 0, 1, &viewport);
    vkCmdSetScissor(commands, 0, 1, &begin.renderArea);
    vkCmdBindPipeline(commands, VK_PIPELINE_BIND_POINT_GRAPHICS, pipelines_[pass]);
    vkCmdBindDescriptorSets(commands, VK_PIPELINE_BIND_POINT_GRAPHICS, layout_, 0, 1, &set, 0, nullptr);
    vkCmdPushConstants(commands, layout_, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof metrics, metrics);
    vkCmdDraw(commands, 3, 1, 0, 0);
    vkCmdEndRenderPass(commands);
  }

 private:
  bool MakeTables() {
    constexpr VkImageUsageFlags kUsage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    if (!Make(area_, AREATEX_WIDTH, AREATEX_HEIGHT, VK_FORMAT_R8G8_UNORM, kUsage) || !Make(search_, SEARCHTEX_WIDTH, SEARCHTEX_HEIGHT, VK_FORMAT_R8_UNORM, kUsage)) return false;
    VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    info.size = AREATEX_SIZE + SEARCHTEX_SIZE;
    info.usage = VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
    if (vkCreateBuffer(device, &info, nullptr, &upload_) != VK_SUCCESS) return false;
    VkMemoryRequirements needs;
    vkGetBufferMemoryRequirements(device, upload_, &needs);
    VkMemoryAllocateInfo memory{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
    memory.allocationSize = needs.size;
    memory.memoryTypeIndex = MemoryType(needs.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    void* data = nullptr;
    if (memory.memoryTypeIndex == UINT32_MAX || vkAllocateMemory(device, &memory, nullptr, &upload_memory_) != VK_SUCCESS || vkBindBufferMemory(device, upload_, upload_memory_, 0) != VK_SUCCESS ||
        vkMapMemory(device, upload_memory_, 0, VK_WHOLE_SIZE, 0, &data) != VK_SUCCESS) return false;
    std::memcpy(data, areaTexBytes, AREATEX_SIZE);
    std::memcpy(static_cast<uint8_t*>(data) + AREATEX_SIZE, searchTexBytes, SEARCHTEX_SIZE);
    vkUnmapMemory(device, upload_memory_);
    return true;
  }

  VkSampler nearest_ = VK_NULL_HANDLE, linear_ = VK_NULL_HANDLE;
  VkDescriptorSetLayout set_layout_ = VK_NULL_HANDLE;
  VkPipelineLayout layout_ = VK_NULL_HANDLE;
  VkDescriptorPool pool_ = VK_NULL_HANDLE;
  VkDescriptorSet sets_[kSlots][3]{};
  VkRenderPass targets_[3]{};
  VkPipeline pipelines_[kPasses]{};
  Image area_, search_;
  VkBuffer upload_ = VK_NULL_HANDLE;
  VkDeviceMemory upload_memory_ = VK_NULL_HANDLE;
  bool has_tables_ = false;
};

}  // namespace

bool Crux2Maker::MakePipelines() {
  const VkDevice device = base_->device;
  VkSamplerCreateInfo sampler{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
  sampler.magFilter = sampler.minFilter = VK_FILTER_LINEAR;
  sampler.addressModeU = sampler.addressModeV = sampler.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  if (vkCreateSampler(device, &sampler, nullptr, &sampler_) != VK_SUCCESS) return false;
  VkDescriptorSetLayoutBinding bindings[4];
  for (uint32_t i = 0; i < 4; ++i) bindings[i] = {i, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_FRAGMENT_BIT, nullptr};
  VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
  set.bindingCount = 4;
  set.pBindings = bindings;
  if (vkCreateDescriptorSetLayout(device, &set, nullptr, &set_layout_) != VK_SUCCESS) return false;
  const VkPushConstantRange range{VK_SHADER_STAGE_FRAGMENT_BIT, 0, 48};
  VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
  layout.setLayoutCount = 1;
  layout.pSetLayouts = &set_layout_;
  layout.pushConstantRangeCount = 1;
  layout.pPushConstantRanges = &range;
  if (vkCreatePipelineLayout(device, &layout, nullptr, &layout_) != VK_SUCCESS) return false;
  for (VkDescriptorPool& one : pools_) {
    const VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 4 * kMostDraws};
    VkDescriptorPoolCreateInfo pool{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    pool.maxSets = kMostDraws;
    pool.poolSizeCount = 1;
    pool.pPoolSizes = &size;
    if (vkCreateDescriptorPool(device, &pool, nullptr, &one) != VK_SUCCESS) return false;
  }
#define CODE(name) {k_##name, sizeof k_##name}
  const std::pair<const uint32_t*, size_t> codes[kPasses] = {CODE(fg0_frag), CODE(fg1_frag), CODE(fg2_frag), CODE(fg3_frag), CODE(fg4_frag), CODE(fg5_frag), CODE(fg6_frag), CODE(fg7_frag)};
#undef CODE
  for (uint32_t i = 0; i < kPasses; ++i) {
    if (!MakePipeline(device, layout_, passes_[i == 7], k_copy_vert, sizeof k_copy_vert, codes[i].first, codes[i].second, pipelines_[i])) return false;
  }
  return true;
}

namespace {

/// The images for one size of the picture.
class Sized {
 public:
  Sized(const Passes& passes, uint32_t w, uint32_t h) : width(w), height(h), passes_(passes) {}
  ~Sized() {
    for (VkFramebuffer one : {into[0], into[1], into_edges, into_weights}) if (one) vkDestroyFramebuffer(passes_.device, one, nullptr);
    for (Image* one : {&pictures[0], &pictures[1], &edges, &weights}) passes_.Drop(*one);
  }
  bool Create() {
    constexpr VkImageUsageFlags kDrawn = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    return passes_.Make(pictures[0], width, height, kPicture, kDrawn) && passes_.Make(pictures[1], width, height, kPicture, kDrawn) && passes_.Make(edges, width, height, kEdges, kDrawn) &&
           passes_.Make(weights, width, height, kWeights, kDrawn) && Frame(Passes::kBlend, pictures[0], into[0]) && Frame(Passes::kBlend, pictures[1], into[1]) &&
           Frame(Passes::kEdge, edges, into_edges) && Frame(Passes::kWeight, weights, into_weights);
  }
  const uint32_t width, height;
  Image pictures[2], edges, weights;
  VkFramebuffer into[2]{}, into_edges = VK_NULL_HANDLE, into_weights = VK_NULL_HANDLE;
  std::unique_ptr<FrameMaker> makers[kFrameMethods];  // of the methods used so far, so that going back to one takes no time
  uint64_t last_use = 0;

 private:
  bool Frame(Passes::Pass pass, const Image& image, VkFramebuffer& frame) const {
    VkFramebufferCreateInfo info{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    info.renderPass = passes_.Target(pass);
    info.attachmentCount = 1;
    info.pAttachments = &image.view;
    info.width = width;
    info.height = height;
    info.layers = 1;
    return vkCreateFramebuffer(passes_.device, &info, nullptr, &frame) == VK_SUCCESS;
  }
  const Passes& passes_;
};

class Effects final : public rex::gpu::vulkan::PictureEffects {
 public:
  explicit Effects(std::function<void(const std::string&)> report) : report_(std::move(report)) {}

  VkImageView Apply(const Input& in) override {
    const bool is_new = in.picture && in.number != number_;
    if (is_new && in.number > number_) effect_report.game += unsigned(in.number - number_);
    const bool smaa = effect_switches.smaa, generate = Generates(effect_switches.frame_generation);
    if (in.picture && ((!smaa && !generate) || !Prepare(in))) {
      effect_report.shown += is_new;
      number_ = in.number;
      valid_ = false;
      sets_pace_ = false;
      pace_.Reset();
      return VK_NULL_HANDLE;
    }
    const uint32_t slot = uint32_t(in.submission % kSlots);
    now_->last_use = in.submission;
    Collect(slot, in);
    if (generate) UseMethod(in);
    // A picture that comes again after the effects were turned on or lost theirs is a new one for them.
    if (in.picture && (is_new || !valid_)) {
      number_ = in.number;
      BeginTime(in, slot);
      passes_.Upload(in.commands);
      const bool has_last = std::exchange(valid_, true);
      current_ ^= 1;
      if (smaa) {
        passes_.Draw(in.commands, slot, Passes::kEdge, now_->into_edges, in.width, in.height, in.picture);
        passes_.Draw(in.commands, slot, Passes::kWeight, now_->into_weights, in.width, in.height, now_->edges.view);
        passes_.Draw(in.commands, slot, Passes::kBlend, now_->into[current_], in.width, in.height, in.picture, now_->weights.view);
      } else {
        passes_.Draw(in.commands, slot, Passes::kCopy, now_->into[current_], in.width, in.height, in.picture);
      }
      to_make_.clear();
      if (is_new && generate && maker_) {
        const unsigned before = pace_.left_out;
        for (const float t : pace_.Next(in.finished, refresh_clock.At(FramePace::Clock::now()), has_last)) to_make_.push_back(t);
        effect_report.left_out += pace_.left_out - before;
        sets_pace_ = pace_.Makes();
        last_new_ = FramePace::Clock::now();
      } else if (!generate) {
        sets_pace_ = false;
        pace_.Reset();
      }
      is_last_due_ = !to_make_.empty();
      is_new_pair_ = true;
      const VkImageView view = Next(in);
      EndTime(in, slot);
      return view;
    }
    if (!HasMore()) return now_->pictures[current_].view;
    if (to_make_.empty()) return Next(in);  // nothing to do for the graphics processor
    BeginTime(in, slot);
    const VkImageView view = Next(in);
    EndTime(in, slot);
    return view;
  }

  bool HasMore() const override { return is_last_due_; }
  /// Not for long after the last picture, so that something on top of a game that stands still goes on moving.
  bool SetsPace() const override { return sets_pace_ && FramePace::Clock::now() - last_new_ < std::chrono::milliseconds(150); }

  void Lost() override {
    valid_ = is_last_due_ = false;
    to_make_.clear();
    pace_.Reset();
    // Whether the first commands for these images ever ran is not known, so they are made anew.
    PutAway();
    for (bool& one : is_timed_) one = false;
  }

  void End() override {
    maker_ = nullptr;
    now_.reset();
    old_.clear();
    passes_.Destroy();
    if (times_) vkDestroyQueryPool(passes_.device, std::exchange(times_, VK_NULL_HANDLE), nullptr);
    passes_.device = VK_NULL_HANDLE;
    is_tried_ = has_failed_ = valid_ = is_last_due_ = false;
    to_make_.clear();
  }

 private:
  static bool Generates(FrameMethod method) { return method != FrameMethod::kOff && effect_report.works[size_t(method)]; }
  void PutAway() {
    maker_ = nullptr;
    if (now_) old_.push_back(std::move(now_));
  }

  /// Makes what the chosen method needs, the first time it is chosen for this size. The game waits for that once.
  void UseMethod(const Input& in) {
    const FrameMethod method = effect_switches.frame_generation;
    if (!Generates(method)) return;
    auto& one = now_->makers[size_t(method)];
    if (!one) {
      const auto from = FramePace::Clock::now();
      one = NewFrameMaker(method);
      const std::string why = one->Create(passes_, in.width, in.height);
      const double ms = std::chrono::duration<double, std::milli>(FramePace::Clock::now() - from).count();
      const std::string name = std::string("Picture effects: frame generation with ") + kFrameMethodNames[size_t(method)];
      if (!why.empty()) {
        report_(name + " does not work here, " + why);
        effect_report.works[size_t(method)] = false;
        maker_ = nullptr;
        one.reset();
        to_make_.clear();
        return;
      }
      char text[80];
      std::snprintf(text, sizeof text, " is ready for %ux%u after %.0f ms", in.width, in.height, ms);
      report_(name + text);
    }
    if (maker_ != one.get()) is_new_pair_ = true;
    maker_ = one.get();
    used_ = method;
  }

  /// What is needed for this size is there afterwards, or false.
  bool Prepare(const Input& in) {
    std::erase_if(old_, [&](const auto& one) { return one->last_use <= in.completed_submission; });
    if (has_failed_) return false;
    const auto fail = [&](const std::string& why) {
      report_("Picture effects: they do not work here, " + why);
      effect_report.smaa_works = false;
      for (auto& one : effect_report.works) one = false;
      has_failed_ = true;
      return false;
    };
    const auto from = FramePace::Clock::now();
    if (!is_tried_) {
      is_tried_ = true;
      if (const char* missing = LoadVulkan(in.get_instance_proc_addr, in.instance, in.device)) return fail(std::string("the driver has no ") + missing);
      passes_.physical = in.physical_device;
      passes_.device = in.device;
      if (!passes_.Create()) return fail("the shaders for the edges could not be made");
      if (in.timestamp_bits) {
        VkQueryPoolCreateInfo info{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO};
        info.queryType = VK_QUERY_TYPE_TIMESTAMP;
        info.queryCount = 2 * kSlots;
        if (vkCreateQueryPool(in.device, &info, nullptr, &times_) != VK_SUCCESS) times_ = VK_NULL_HANDLE;
      }
    }
    if (now_ && now_->width == in.width && now_->height == in.height) return true;
    PutAway();
    valid_ = is_last_due_ = false;
    to_make_.clear();
    pace_.Reset();
    now_ = std::make_unique<Sized>(passes_, in.width, in.height);
    if (!now_->Create()) {
      now_.reset();
      return fail("there is no memory for the pictures");
    }
    char text[100];
    std::snprintf(text, sizeof text, "Picture effects: ready for %ux%u after %.0f ms", in.width, in.height, std::chrono::duration<double, std::milli>(FramePace::Clock::now() - from).count());
    report_(text);
    return true;
  }

  /// The next picture to show: one that is made now, or after these the game's own.
  VkImageView Next(const Input& in) {
    ++effect_report.shown;
    if (to_make_.empty()) {
      is_last_due_ = false;
      return now_->pictures[current_].view;
    }
    const float t = to_make_.front();
    to_make_.pop_front();
    const VkImageView made = maker_ ? maker_->Record(in.commands, uint32_t(in.submission % kSlots), now_->pictures[current_ ^ 1].view, now_->pictures[current_].view, t, std::exchange(is_new_pair_, false)) : VK_NULL_HANDLE;
    if (!made) {
      report_(std::string("Picture effects: frame generation with ") + kFrameMethodNames[size_t(used_)] + " stopped" + (maker_ ? std::string(": ") + maker_->Error() : std::string()));
      effect_report.works[size_t(used_)] = false;
      maker_ = nullptr;
      to_make_.clear();
      is_last_due_ = false;
      return now_->pictures[current_].view;
    }
    ++effect_report.made;
    return made;
  }

  void BeginTime(const Input& in, uint32_t slot) {
    if (!times_) return;
    vkCmdResetQueryPool(in.commands, times_, 2 * slot, 2);
    vkCmdWriteTimestamp(in.commands, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, times_, 2 * slot);  // when all before it is done
  }
  void EndTime(const Input& in, uint32_t slot) {
    if (!times_) return;
    vkCmdWriteTimestamp(in.commands, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, times_, 2 * slot + 1);
    is_timed_[slot] = true;
  }
  /// The last submission of this slot is finished.
  void Collect(uint32_t slot, const Input& in) {
    if (!std::exchange(is_timed_[slot], false)) return;
    uint64_t ticks[2];
    if (vkGetQueryPoolResults(in.device, times_, 2 * slot, 2, sizeof ticks, ticks, sizeof ticks[0], VK_QUERY_RESULT_64_BIT) != VK_SUCCESS) return;
    const uint64_t mask = in.timestamp_bits >= 64 ? ~0ull : (1ull << in.timestamp_bits) - 1;
    const auto us = unsigned(std::min(double((ticks[1] - ticks[0]) & mask) * in.timestamp_period / 1000, 1e6));
    effect_report.graphics_us += us;
    ++effect_report.measured;
    if (us > effect_report.longest_us) effect_report.longest_us = us;
  }

  std::function<void(const std::string&)> report_;
  Passes passes_;
  std::unique_ptr<Sized> now_;
  std::vector<std::unique_ptr<Sized>> old_;  // the graphics processor may still use them
  VkQueryPool times_ = VK_NULL_HANDLE;
  bool is_timed_[kSlots]{};
  bool is_tried_ = false, has_failed_ = false;
  uint64_t number_ = 0;
  int current_ = 0;
  bool valid_ = false;  // the game's last picture is in pictures[current_]
  std::deque<float> to_make_;
  FrameMaker* maker_ = nullptr;  // one of now_
  FrameMethod used_ = FrameMethod::kOff;
  bool is_new_pair_ = false;  // nothing was made yet between the last two of the game
  bool is_last_due_ = false;  // the game's own picture after those that are made
  FramePace pace_;
  bool sets_pace_ = false;
  FramePace::Clock::time_point last_new_{};
};

}  // namespace
}  // namespace PS5ComputeFX

void StartPictureEffects(std::function<void(const std::string&)> report) {
  static PS5ComputeFX::Effects effects(std::move(report));
  rex::gpu::vulkan::picture_effects = &effects;
}
