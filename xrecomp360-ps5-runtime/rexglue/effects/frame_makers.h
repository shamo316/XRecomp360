// SPDX-License-Identifier: GPL-3.0-or-later
// The ways to make a picture between two of the game, behind one interface: Crux2's own motion search, the optical flow of FSR 3 as Crux2 uses it, and the
// network and the plain mix of MihawkGen. The order of the passes of the first is that of ogbox_framegen.cpp from OGBox by Press5elect, see NOTICE.txt.
#pragma once
#include <algorithm>
#include <initializer_list>
#include <memory>
#include <string>
#include <utility>

#include "effect_images.h"
#include "mihawkgen/include/framegen.h"
#include "mihawkgen/model.h"
#include "picture_effects.h"
#include "ps5_compute_fx.h"

namespace PS5ComputeFX {

class FrameMaker {
 public:
  virtual ~FrameMaker() = default;
  /// Why it does not work, or nothing. base stays valid for as long as this exists.
  virtual std::string Create(const Base& base, uint32_t width, uint32_t height) = 0;
  /// Makes the picture at t between older (0) and newer (1), both ready for shaders to read, and so is the one that comes back. Null if it did not work.
  /// is_new says that these two are not those of the last call. A slot comes again only after its last commands are done.
  virtual VkImageView Record(VkCommandBuffer commands, uint32_t slot, VkImageView older, VkImageView newer, float t, bool is_new) = 0;
  virtual const char* Error() const { return "unknown"; }
};

/// Crux2's own search: blocks of a small grey copy of both pictures are looked for, from coarse to fine.
class Crux2Maker final : public FrameMaker {
  static constexpr VkFormat kNumbers = VK_FORMAT_R16G16B16A16_SFLOAT;
  static constexpr uint32_t kPasses = 8, kMostDraws = 24;
  struct Target : Image {
    VkFramebuffer frame = VK_NULL_HANDLE;
    uint32_t width = 0, height = 0;
  };
  /// A picture that a pass reads.
  struct Source {
    VkImageView view;
    uint32_t width, height;
    Source(const Target& target) : view(target.view), width(target.width), height(target.height) {}
    Source(VkImageView v, uint32_t w, uint32_t h) : view(v), width(w), height(h) {}
  };

 public:
  ~Crux2Maker() override {
    if (!base_) return;
    const VkDevice device = base_->device;
    const auto drop = [&](Target& one) {
      if (one.frame) vkDestroyFramebuffer(device, one.frame, nullptr);
      base_->Drop(one);
    };
    for (Target& one : pairs_) drop(one);
    for (Target& one : moves_) drop(one);
    for (Target& one : ones_) drop(one);
    drop(made_);
    for (VkPipeline one : pipelines_) if (one) vkDestroyPipeline(device, one, nullptr);
    for (VkDescriptorPool one : pools_) if (one) vkDestroyDescriptorPool(device, one, nullptr);
    for (VkRenderPass one : passes_) if (one) vkDestroyRenderPass(device, one, nullptr);
    if (layout_) vkDestroyPipelineLayout(device, layout_, nullptr);
    if (set_layout_) vkDestroyDescriptorSetLayout(device, set_layout_, nullptr);
    if (sampler_) vkDestroySampler(device, sampler_, nullptr);
  }

  std::string Create(const Base& base, uint32_t width, uint32_t height) override {
    base_ = &base;
    if (!MakePass(kNumbers, passes_[0]) || !MakePass(kPicture, passes_[1]) || !MakePipelines()) return "the shaders could not be made";
    const auto half = [](uint32_t size) { return std::max((size + 1) / 2, 1u); };
    uint32_t w = half(half(width)), h = half(half(height));
    bool good = true;
    for (Target& one : pairs_) {
      good = good && MakeTarget(one, w, h, kNumbers);
      w = half(w), h = half(h);
    }
    static constexpr int kSizeOf[] = {4, 4, 4, 3, 2, 1, 1};
    for (size_t i = 0; i < 7; ++i) good = good && MakeTarget(moves_[i], pairs_[kSizeOf[i]].width, pairs_[kSizeOf[i]].height, kNumbers);
    for (Target& one : ones_) good = good && MakeTarget(one, 1, 1, kNumbers);
    good = good && MakeTarget(made_, width, height, kPicture);
    return good ? "" : "there is no memory";
  }

  VkImageView Record(VkCommandBuffer commands, uint32_t slot, VkImageView older_view, VkImageView newer_view, float t, bool is_new) override {
    if (vkResetDescriptorPool(base_->device, pools_[slot], 0) != VK_SUCCESS) return VK_NULL_HANDLE;
    commands_ = commands, slot_ = slot, good_ = true;
    const Source older{older_view, made_.width, made_.height}, newer{newer_view, made_.width, made_.height};
    auto& [first64, move64, spread, move32, move16, move8, all] = moves_;
    auto& [camera0, camera, whole] = ones_;
    if (!std::exchange(is_started_, true)) {
      // The first pass has this bound before anything was drawn into it.
      Move(commands, camera.image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT);
    }
    if (is_new) {
      Draw(0, pairs_[0], {older, newer});
      for (size_t i = 1; i < 5; ++i) Draw(1, pairs_[i], {pairs_[i - 1]});
      Draw(2, first64, {pairs_[4], camera}, 0, 0, 1, 4);
      Draw(3, camera0, {first64, camera}, 0, 0);
      Draw(3, camera, {first64, camera0}, 0, 1);
      Draw(2, move64, {pairs_[4], camera}, 0, 1, 1, 4);
      Draw(4, spread, {move64});
      Draw(4, move64, {spread});
      Draw(2, move32, {pairs_[3], move64}, 0, 1, 2, 3);
      Draw(2, move16, {pairs_[2], move32}, 0, 1, 2, 3);
      Draw(2, move8, {pairs_[1], move16}, 0, 2, 0, 1);
      Draw(5, all, {move8});
      Draw(6, whole, {all, move8});
    }
    Draw(7, made_, {older, newer, all, whole}, t);
    return good_ ? made_.view : VK_NULL_HANDLE;
  }
  const char* Error() const override { return "no room for what the shaders read"; }

 private:
  void Draw(uint32_t pass, const Target& into, std::initializer_list<Source> from, float t = 0, float how = 0, float soft = 0, float reach = 0) {
    VkDescriptorSetAllocateInfo allocate{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, nullptr, pools_[slot_], 1, &set_layout_};
    VkDescriptorSet set = VK_NULL_HANDLE;
    if (vkAllocateDescriptorSets(base_->device, &allocate, &set) != VK_SUCCESS) {
      good_ = false;
      return;
    }
    VkDescriptorImageInfo images[4];
    VkWriteDescriptorSet writes[4];
    uint32_t count = 0;
    for (const Source& one : from) {
      images[count] = {sampler_, one.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
      writes[count] = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
      writes[count].dstSet = set;
      writes[count].dstBinding = count;
      writes[count].descriptorCount = 1;
      writes[count].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
      writes[count].pImageInfo = &images[count];
      ++count;
    }
    vkUpdateDescriptorSets(base_->device, count, writes, 0, nullptr);
    VkRenderPassBeginInfo begin{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    begin.renderPass = passes_[pass == 7];
    begin.framebuffer = into.frame;
    begin.renderArea.extent = {into.width, into.height};
    vkCmdBeginRenderPass(commands_, &begin, VK_SUBPASS_CONTENTS_INLINE);
    const float w = float(into.width), h = float(into.height), from_w = float(from.begin()->width), from_h = float(from.begin()->height);
    const VkViewport viewport{0, 0, w, h, 0, 1};
    const float numbers[12] = {w, h, 1 / w, 1 / h, from_w, from_h, 1 / from_w, 1 / from_h, t, how, soft, reach};
    vkCmdSetViewport(commands_, 0, 1, &viewport);
    vkCmdSetScissor(commands_, 0, 1, &begin.renderArea);
    vkCmdBindPipeline(commands_, VK_PIPELINE_BIND_POINT_GRAPHICS, pipelines_[pass]);
    vkCmdBindDescriptorSets(commands_, VK_PIPELINE_BIND_POINT_GRAPHICS, layout_, 0, 1, &set, 0, nullptr);
    vkCmdPushConstants(commands_, layout_, VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof numbers, numbers);
    vkCmdDraw(commands_, 3, 1, 0, 0);
    vkCmdEndRenderPass(commands_);
  }

  bool MakeTarget(Target& one, uint32_t width, uint32_t height, VkFormat format) const {
    one.width = width, one.height = height;
    if (!base_->Make(one, width, height, format, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT)) return false;
    VkFramebufferCreateInfo info{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    info.renderPass = passes_[format == kPicture];
    info.attachmentCount = 1;
    info.pAttachments = &one.view;
    info.width = width;
    info.height = height;
    info.layers = 1;
    return vkCreateFramebuffer(base_->device, &info, nullptr, &one.frame) == VK_SUCCESS;
  }

  bool MakePass(VkFormat format, VkRenderPass& pass) const { return MakeRenderPass(base_->device, format, VK_ATTACHMENT_LOAD_OP_DONT_CARE, pass); }
  bool MakePipelines();  // where the shaders are

  const Base* base_ = nullptr;
  Target pairs_[5], moves_[7], ones_[3], made_;
  VkSampler sampler_ = VK_NULL_HANDLE;
  VkDescriptorSetLayout set_layout_ = VK_NULL_HANDLE;
  VkPipelineLayout layout_ = VK_NULL_HANDLE;
  VkRenderPass passes_[2]{};  // for numbers, and for the picture
  VkPipeline pipelines_[kPasses]{};
  VkDescriptorPool pools_[kSlots]{};
  VkCommandBuffer commands_ = VK_NULL_HANDLE;
  uint32_t slot_ = 0;
  bool is_started_ = false, good_ = true;
};

/// Those that write their picture with a compute shader.
class ComputeMaker : public FrameMaker {
 public:
  ~ComputeMaker() override {
    if (base_) base_->Drop(made_);
  }

 protected:
  bool MakePicture(const Base& base, uint32_t width, uint32_t height, VkFormat format) {
    base_ = &base;
    return base.Make(made_, width, height, format, VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_SAMPLED_BIT);
  }
  void Before(VkCommandBuffer commands) const {
    Move(commands, made_.image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL, kReaders, 0, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT);
  }
  void After(VkCommandBuffer commands) const {
    Move(commands, made_.image, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT, kReaders, VK_ACCESS_SHADER_READ_BIT);
  }
  const Base* base_ = nullptr;
  Image made_;
};

class FlowMaker final : public ComputeMaker {
 public:
  ~FlowMaker() override { flow_.Destroy(); }
  std::string Create(const Base& base, uint32_t width, uint32_t height) override {
    Device device;
    device.physicalDevice = base.physical;
    device.device = base.device;
    device.framesInFlight = kSlots;
    if (!MakePicture(base, width, height, kMade)) return "there is no memory";
    return flow_.Create(device, width, height, kMade, Quality::Best) ? "" : flow_.LastError();
  }
  VkImageView Record(VkCommandBuffer commands, uint32_t, VkImageView older, VkImageView newer, float t, bool) override {
    Before(commands);
    FrameGenInput input;
    input.previous = older;
    input.current = newer;
    input.output = made_.view;
    input.t = t;
    const bool good = flow_.Record(commands, input);
    After(commands);
    return good ? made_.view : VK_NULL_HANDLE;
  }
  const char* Error() const override { return flow_.LastError(); }

 private:
  OpticalFlowFG flow_;
};

class MihawkMaker final : public ComputeMaker {
 public:
  explicit MihawkMaker(bool network) : method_(network ? FG_METHOD_NEURAL : FG_METHOD_BLEND) {}
  ~MihawkMaker() override {
    if (context_) fg_context_destroy(context_);
  }
  std::string Create(const Base& base, uint32_t width, uint32_t height) override {
    constexpr VkFormat kFormat = VK_FORMAT_R8G8B8A8_UNORM;  // the only one that its shaders write
    if (!MakePicture(base, width, height, kFormat)) return "there is no memory";
    fg_create_info info{};
    info.device = base.device;
    info.physical_device = base.physical;
    info.width = width;
    info.height = height;
    info.slots = kSlots;
    info.output_format = kFormat;
    char error[256] = "unknown";
    if (fg_context_create(&info, &context_, error, sizeof error) != VK_SUCCESS) return error;
    const auto network = MihawkGenNetwork();
    if (method_ == FG_METHOD_NEURAL && fg_context_load_network(context_, network.data(), network.size(), error, sizeof error) != VK_SUCCESS) return error;
    return fg_method_available(context_, method_) ? "" : error;
  }
  VkImageView Record(VkCommandBuffer commands, uint32_t slot, VkImageView older, VkImageView newer, float t, bool) override {
    Before(commands);
    fg_frame_pair pair{};
    pair.prev_color = older;
    pair.next_color = newer;
    // These two methods do not read them, but they are bound.
    pair.prev_depth = pair.next_depth = pair.next_motion = newer;
    pair.t = t;
    fg_record_generate(context_, commands, slot, method_, &pair, made_.view);
    After(commands);
    return made_.view;
  }

 private:
  const fg_method method_;
  fg_context* context_ = nullptr;
};

inline std::unique_ptr<FrameMaker> NewFrameMaker(FrameMethod method) {
  if (method == FrameMethod::kCrux2) return std::make_unique<Crux2Maker>();
  if (method == FrameMethod::kFlow) return std::make_unique<FlowMaker>();
  return std::make_unique<MihawkMaker>(method == FrameMethod::kMihawkGen);
}

}  // namespace PS5ComputeFX
