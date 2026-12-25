#ifndef WORLDLINE_COMMON_NATURAL_SPLINE_H_
#define WORLDLINE_COMMON_NATURAL_SPLINE_H_

// Part of autau, not of the upstream worldline sources. Upstream depends on a
// GPL-licensed spline header here; this is an independent implementation.

#include <vector>

namespace worldline {

// Interpolating cubic spline with zero second derivative at both ends.
// Knots must be strictly increasing. Outside of them the end segments go on.
class NaturalSpline {
 public:
  NaturalSpline(std::vector<double> xs, std::vector<double> ys);
  double operator()(double x) const;

 private:
  std::vector<double> xs_;
  std::vector<double> ys_;
  std::vector<double> m_;  // second derivative at each knot
};

}  // namespace worldline

#endif  // WORLDLINE_COMMON_NATURAL_SPLINE_H_
