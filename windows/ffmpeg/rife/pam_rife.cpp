// RIFE 4.26 inference for the pamrife FFmpeg filter.
#include "../pam_rife.h"
#include <windows.h>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
#include "command.h"
#include "datareader.h"
#include "net.h"
#include "pipeline.h"

extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace {
// The coarsest block of the 4.26 network needs 64-pixel alignment.
constexpr int padded_size(int value) { return (value + 63) & ~63; }

struct Resource {
    const unsigned char* data;
    DWORD size;
    explicit Resource(int id) {
        HMODULE dll = reinterpret_cast<HMODULE>(&__ImageBase);
        HRSRC entry = FindResourceW(dll, MAKEINTRESOURCEW(id), MAKEINTRESOURCEW(10));
        size = SizeofResource(dll, entry);
        data = static_cast<const unsigned char*>(LockResource(LoadResource(dll, entry)));
    }
};

// The only nonstandard layer in this model. Both inputs are unpacked
// planar tensors and stay resident on the GPU throughout the network.
class Warp final : public ncnn::Layer {
    std::unique_ptr<ncnn::Pipeline> pipeline;
public:
    Warp() { support_vulkan = true; }

    int create_pipeline(const ncnn::Option& opt) override {
        Resource source(103);
        std::vector<uint32_t> code;
        if (!vkdev || !source.data ||
            ncnn::compile_spirv_module(reinterpret_cast<const char*>(source.data),
                                        source.size, opt, code) != 0)
            return -1;
        pipeline = std::make_unique<ncnn::Pipeline>(vkdev);
        pipeline->set_optimal_local_size_xyz(8, 8, 1);
        if (pipeline->create(code.data(), code.size() * sizeof(uint32_t), {})) return -1;
        return pipeline->shader_info().push_constant_count == 6 ? 0 : -1;
    }

    int forward(const std::vector<ncnn::VkMat>& in, std::vector<ncnn::VkMat>& out,
                ncnn::VkCompute& cmd, const ncnn::Option& opt) const override {
        const auto& image = in[0];
        const auto& flow = in[1];
        if (!pipeline || image.w != flow.w || image.h != flow.h || flow.c != 2 ||
            image.elempack != 1 || flow.elempack != 1)
            return -1;
        auto& result = out[0];
        result.create_like(image, opt.blob_vkallocator);
        if (result.empty()) return -100;
        std::vector<ncnn::vk_constant_type> args(6);
        args[0].u32 = image.w;
        args[1].u32 = image.h;
        args[2].u32 = image.c;
        args[3].u32 = static_cast<uint32_t>(image.cstep);
        args[4].u32 = static_cast<uint32_t>(flow.cstep);
        args[5].u32 = static_cast<uint32_t>(result.cstep);
        cmd.record_pipeline(pipeline.get(), {image, flow, result}, args, result);
        return 0;
    }
};

// Multiple slow passes may be active in the same filter graph. Share the
// network, but keep each pass's pictures separate. Tear down Vulkan before
// FreeLibrary, outside the Windows loader lock.
std::mutex gpu;
std::unique_ptr<ncnn::Net> network;
int users = 0;

bool load_network() {
    char system[MAX_PATH];
    const UINT len = GetSystemDirectoryA(system, MAX_PATH);
    if (!len || len >= MAX_PATH) return false;
    const auto loader = std::string(system) + "\\vulkan-1.dll";
    if (ncnn::create_gpu_instance(loader.c_str()) != 0) return false;
    const int device = ncnn::get_default_gpu_index();
    if (device < 0 || ncnn::get_gpu_info(device).type() == 3) return false;

    Resource params(101), weights(102);
    if (!params.data || !weights.data) return false;
    auto model = std::make_unique<ncnn::Net>();
    model->opt.use_vulkan_compute = true;
    model->opt.use_fp16_arithmetic = false;
    model->set_vulkan_device(device);
    auto creator = [](void*) -> ncnn::Layer* { return new Warp; };
    ncnn::DataReaderFromMemory graph(params.data, params.size);
    ncnn::DataReaderFromMemory data(weights.data, weights.size);
    if (model->register_custom_layer("rife.Warp", creator) ||
        model->load_param(graph) || !model->opt.use_vulkan_compute ||
        model->load_model(data))
        return false;
    network = std::move(model);
    return true;
}

struct Pass {
    int width, height;
    ncnn::Mat left, right, time;
    // Only Max Quality needs a second RGB buffer. Reuse it for the whole pass.
    std::vector<uint8_t> reverse_rgb;

    // The model expects RGB in [0,1] with right and bottom padding to
    // the model's input size. Prepare each input pair once even at 0.125x.
    bool prepare(ncnn::Mat& dst, const uint8_t* rgb) const {
        auto pixels = ncnn::Mat::from_pixels(rgb, ncnn::Mat::PIXEL_RGB, width, height);
        if (pixels.empty()) return false;
        constexpr float scale[] = {1.f / 255, 1.f / 255, 1.f / 255};
        pixels.substract_mean_normalize(nullptr, scale);
        ncnn::copy_make_border(pixels, dst, 0, time.h - height, 0, time.w - width,
                               ncnn::BORDER_CONSTANT, 0.f);
        return !dst.empty();
    }

    int interpolate(const uint8_t* a, const uint8_t* b, float t, uint8_t* rgb) {
        if ((a == nullptr) != (b == nullptr)) return -1;
        if (a && (!prepare(left, a) || !prepare(right, b))) return -1;
        if (left.empty() || right.empty()) return -1;
        if (predict(left, right, t, rgb)) return -1;
        if (reverse_rgb.empty()) return 0;

        // Reversing the pair also reverses time. Both predictions must
        // describe the same instant, including non-midpoint samples.
        if (predict(right, left, 1.f - t, reverse_rgb.data())) return -1;
        for (size_t i = 0; i < reverse_rgb.size(); ++i)
            rgb[i] = static_cast<uint8_t>((rgb[i] + reverse_rgb[i] + 1) / 2);
        return 0;
    }

    int predict(const ncnn::Mat& first, const ncnn::Mat& second, float t, uint8_t* rgb) {
        time.fill(t);
        auto ex = network->create_extractor();
        ncnn::Mat picture;
        if (ex.input("in0", first) || ex.input("in1", second) || ex.input("in2", time) ||
            ex.extract("out0", picture) || picture.empty() || picture.c != 3 ||
            picture.w != time.w || picture.h != time.h)
            return -1;
        ncnn::Mat cropped;
        ncnn::copy_cut_border(picture, cropped, 0, time.h - height, 0, time.w - width);
        if (cropped.empty()) return -1;
        constexpr float bias[] = {-0.5f / 255, -0.5f / 255, -0.5f / 255};
        constexpr float scale[] = {255.f, 255.f, 255.f};
        cropped.substract_mean_normalize(bias, scale);
        cropped.to_pixels(rgb, ncnn::Mat::PIXEL_RGB);
        return 0;
    }
};
} // namespace

extern "C" void* pam_rife_open_preset(int width, int height, PamRifePreset preset) {
    if (width <= 0 || width > 4096 || height <= 0 || height > 4096) return nullptr;
    if (preset != PAM_RIFE_BALANCED && preset != PAM_RIFE_MAX_QUALITY) return nullptr;
    std::lock_guard<std::mutex> lock(gpu);
    try {
        auto pass = std::make_unique<Pass>();
        pass->width = width;
        pass->height = height;
        if (preset == PAM_RIFE_MAX_QUALITY)
            pass->reverse_rgb.resize(static_cast<size_t>(width) * height * 3);
        pass->time.create(padded_size(width), padded_size(height), 1);
        if (pass->time.empty()) return nullptr;
        if (!network && !load_network()) {
            ncnn::destroy_gpu_instance();
            return nullptr;
        }
        ++users;
        return pass.release();
    } catch (...) {
        if (!users) ncnn::destroy_gpu_instance();
        return nullptr;
    }
}

extern "C" int pam_rife_process(void* handle, const uint8_t* rgb0,
                                const uint8_t* rgb1, float timestep, uint8_t* result) {
    if (!handle || !result || !(timestep > 0 && timestep < 1)) return -1;
    try {
        std::lock_guard<std::mutex> lock(gpu);
        return static_cast<Pass*>(handle)->interpolate(rgb0, rgb1, timestep, result);
    } catch (...) {
        return -1;
    }
}

extern "C" void pam_rife_close(void* handle) {
    if (!handle) return;
    std::lock_guard<std::mutex> lock(gpu);
    delete static_cast<Pass*>(handle);
    if (--users == 0) {
        network.reset();
        ncnn::destroy_gpu_instance();
    }
}
