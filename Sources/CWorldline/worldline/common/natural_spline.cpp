#include "natural_spline.h"

#include <algorithm>
#include <cstddef>
#include <utility>

namespace worldline {

NaturalSpline::NaturalSpline(std::vector<double> xs, std::vector<double> ys)
    : xs_(std::move(xs)), ys_(std::move(ys)), m_(xs_.size(), 0.0) {
  const std::size_t n = xs_.size();
  if (n < 3) {
    return;
  }
  // Continuity of the first derivative at the inner knots gives a tridiagonal
  // system for the second derivatives; m_[0] = m_[n - 1] = 0. Forward sweep of
  // the Thomas algorithm, then back substitution.
  std::vector<double> upper(n, 0.0);
  for (std::size_t i = 1; i + 1 < n; ++i) {
    const double h0 = xs_[i] - xs_[i - 1];
    const double h1 = xs_[i + 1] - xs_[i];
    const double rhs =
        6.0 * ((ys_[i + 1] - ys_[i]) / h1 - (ys_[i] - ys_[i - 1]) / h0);
    const double pivot = 2.0 * (h0 + h1) - h0 * upper[i - 1];
    upper[i] = h1 / pivot;
    m_[i] = (rhs - h0 * m_[i - 1]) / pivot;
  }
  m_[n - 1] = 0.0;
  for (std::size_t i = n - 2; i > 0; --i) {
    m_[i] -= upper[i] * m_[i + 1];
  }
}

double NaturalSpline::operator()(double x) const {
  if (xs_.empty()) {
    return 0.0;
  }
  if (xs_.size() == 1) {
    return ys_[0];
  }
  const std::size_t after = static_cast<std::size_t>(
      std::upper_bound(xs_.begin(), xs_.end(), x) - xs_.begin());
  const std::size_t hi =
      std::min(std::max<std::size_t>(after, 1), xs_.size() - 1);
  const std::size_t lo = hi - 1;
  const double h = xs_[hi] - xs_[lo];
  const double a = (xs_[hi] - x) / h;
  const double b = (x - xs_[lo]) / h;
  return a * ys_[lo] + b * ys_[hi] +
         ((a * a * a - a) * m_[lo] + (b * b * b - b) * m_[hi]) * h * h / 6.0;
}

}  // namespace worldline
