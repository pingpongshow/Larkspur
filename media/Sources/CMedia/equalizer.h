#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>

/* Ten bands an octave apart, from 32 Hz to 16 kHz, and a preamp: as the
 * equalizer of a stereo. Works on both channels as floats, 48000 times a second. */
class Equalizer {
public:
    static constexpr int kBands = 10;
    static constexpr double kFrequencies[kBands] = {32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};
    struct Setting {
        bool is_on = false;
        double preamp = 0;                 // In decibels, −12 to 12.
        std::array<double, kBands> bands{}; // The same.
        bool operator==(const Setting &) const = default;
    };
    void set(const Setting &s) {
        if (s == setting) return;
        setting = s;
        for (int i = 0; i < kBands; i++) coefficients(i, std::clamp(s.bands[i], -12., 12.));
        gain = std::pow(10, std::clamp(s.preamp, -12., 12.) / 20);
        is_flat = !s.is_on || (s.preamp == 0 && std::all_of(s.bands.begin(), s.bands.end(), [](double b) { return b == 0; }));
    }
    /* Forgets what came before, as after a jump. */
    void reset() { for (auto &b : state) b = {}; }
    void apply(float *samples, size_t frames) {
        if (is_flat) return;
        for (size_t f = 0; f < frames; f++)
            for (int c = 0; c < 2; c++) {
                double x = samples[f * 2 + c] * gain;
                for (int i = 0; i < kBands; i++) {
                    if (filter[i].is_flat) continue;
                    auto &z = state[i * 2 + c];
                    const auto &k = filter[i];
                    const double y = k.b0 * x + z.z1;
                    z.z1 = k.b1 * x - k.a1 * y + z.z2;
                    z.z2 = k.b2 * x - k.a2 * y;
                    x = y;
                }
                // Softly, rather than a hard edge that crackles.
                samples[f * 2 + c] = float(std::fabs(x) <= 0.9 ? x : std::copysign(0.9 + 0.1 * std::tanh((std::fabs(x) - 0.9) / 0.1), x));
            }
    }

private:
    struct Biquad { double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0; bool is_flat = true; };
    struct Memory { double z1 = 0, z2 = 0; };
    Setting setting{false, 0, {}};
    std::array<Biquad, kBands> filter{};
    std::array<Memory, kBands * 2> state{};
    double gain = 1;
    bool is_flat = true;
    /* A peak an octave wide (Robert Bristow-Johnson's cookbook). */
    void coefficients(int i, double decibels) {
        if (decibels == 0) { filter[i] = {}; return; }
        const double a = std::pow(10, decibels / 40), w = 2 * M_PI * std::min(kFrequencies[i], 20000.) / 48000, alpha = std::sin(w) / (2 * 1.414), cw = std::cos(w);
        const double a0 = 1 + alpha / a;
        filter[i] = {(1 + alpha * a) / a0, -2 * cw / a0, (1 - alpha * a) / a0, -2 * cw / a0, (1 - alpha / a) / a0, false};
    }
};
