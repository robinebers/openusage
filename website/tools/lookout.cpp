// Offline effects for the original 1312 × 1199 lookout illustration.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <iterator>
#include <string>
#include <vector>
#include <webp/encode.h>

struct Pixel { uint8_t r, g, b, a; };

uint8_t channel(double value) {
    return std::lround(std::clamp(value, 0., 255.));
}

bool render(const std::string& path, int w, int h, Pixel (*sample)(int, int)) {
    std::vector<Pixel> pixels(w * h);
    for (int y = 0; y < h; ++y)
        for (int x = 0; x < w; ++x)
            pixels[y*w+x] = sample(x, y);

    uint8_t* encoded = nullptr;
    size_t bytes = WebPEncodeRGBA(&pixels[0].r, w, h, w*4, 94, &encoded);
    if (!bytes) return false;
    auto file = std::fopen(path.c_str(), "wb");
    bool ok = file && std::fwrite(encoded, 1, bytes, file) == bytes;
    WebPFree(encoded);
    if (file && std::fclose(file) != 0) ok = false;
    if (!ok) std::perror(path.c_str());
    return ok;
}

Pixel glint(int x, int y) {
    double u = std::abs((2*x+1.)/160 - 1);
    double v = std::abs((2*y+1.)/160 - 1);
    double rays = std::max(0., 1 - std::pow(u, .46) - std::pow(v, .46));
    double halo = .55 * std::exp(-6 * std::hypot(u, v));
    return {255, 240, 183, channel(255 * (9*rays + halo))};
}

// Two stepped eyelids. Shear the pixel grid to match the tilted CRT.
Pixel blink(int x, int y) {
    bool left = x < 100;
    double v = y - (left ? 63 : 77);
    double u = x - (left ? 52 : 154) - .21*v;
    double edge = std::max(std::abs(u) - (left ? 32 : 29),
                           std::abs(v) - (left ? 50 : 45));
    double alpha = std::clamp(1 - edge/9, 0., 1.);
    double step = std::abs(u) < 14 ? 0 : 10;
    bool lit = std::abs(u) < (left ? 33 : 28) && std::abs(v - .06*u - step) < 7;
    uint32_t hash = (x + 211*y) * 2654435761u;
    double grain = ((hash ^ (hash >> 11)) % 17) - 8.;
    if (lit) return {255, channel(233+grain), channel(177+grain), 255};
    return {channel(20+grain), channel(31+grain), channel(39+grain), channel(255*alpha)};
}

// Follow the top of the eyepiece across the moon and the case. The original
// transparency supplies the outer silhouette. Fade inside the gloves at the wrists.
Pixel grip(int x, int y) {
    if (x < 690 || y < 340 || y > 665) return {};
    struct Point { double x, y; };
    static constexpr Point edge[] = {
        {690,520}, {697,492}, {706,479}, {720,470}, {750,455}, {771,453},
        {783,446}, {786,433}, {787,429}, {804,417}, {819,413}, {831,420},
        {846,412}, {858,411}, {877,423}, {889,412}, {890,340}
    };
    double top = 340;
    for (size_t i = 1; i < std::size(edge); ++i) {
        auto a = edge[i-1], b = edge[i];
        if (x <= b.x) {
            top = a.y + (b.y-a.y)*(x-a.x)/(b.x-a.x);
            break;
        }
    }
    // The far glove meets the barrel higher on the outside edge.
    double end = 645 - std::clamp((x-917.)*.27, 0., 39.);
    double alpha = std::min({(y-top+2)/3, (x-690.)/9, (end-y)/20});
    return {255, 255, 255, channel(255*alpha)};
}

int main(int argc, char** argv) {
    if (argc != 2) {
        std::fprintf(stderr, "Usage: lookout output-directory\n");
        return 1;
    }
    auto dir = std::string(argv[1]) + "/";
    return render(dir+"glint.webp", 160, 160, glint)
        && render(dir+"blink.webp", 210, 130, blink)
        && render(dir+"grip.webp", 1312, 1199, grip) ? 0 : 1;
}
