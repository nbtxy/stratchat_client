#include "engine/executor.hpp"

#include <exception>
#include <spdlog/spdlog.h>

namespace stratchat {

SerialExecutor::SerialExecutor() : worker_([this]() { run(); }) {}

SerialExecutor::~SerialExecutor() { shutdown(); }

void SerialExecutor::post(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(mu_);
    if (stopping_) return;
    queue_.push(std::move(task));
  }
  cv_.notify_one();
}

void SerialExecutor::drain() {
  std::mutex done_mu;
  std::condition_variable done_cv;
  bool done = false;
  {
    std::lock_guard<std::mutex> lock(mu_);
    if (stopping_) return;
    queue_.push([&]() {
      {
        std::lock_guard<std::mutex> lk(done_mu);
        done = true;
      }
      done_cv.notify_one();
    });
  }
  cv_.notify_one();
  std::unique_lock<std::mutex> lk(done_mu);
  done_cv.wait(lk, [&]() { return done; });
}

void SerialExecutor::shutdown() {
  {
    std::lock_guard<std::mutex> lock(mu_);
    if (stopping_) return;
    stopping_ = true;
  }
  cv_.notify_one();
  if (worker_.joinable()) {
    worker_.join();
  }
}

void SerialExecutor::run() {
  while (true) {
    std::function<void()> task;
    {
      std::unique_lock<std::mutex> lock(mu_);
      cv_.wait(lock, [this]() { return stopping_ || !queue_.empty(); });
      if (stopping_ && queue_.empty()) break;
      task = std::move(queue_.front());
      queue_.pop();
    }
    if (task) {
      try {
        task();
      } catch (const std::exception& ex) {
        spdlog::error("SerialExecutor uncaught std::exception: {}", ex.what());
      } catch (...) {
        spdlog::error("SerialExecutor uncaught unknown exception");
      }
    }
  }
}

}  // namespace stratchat
