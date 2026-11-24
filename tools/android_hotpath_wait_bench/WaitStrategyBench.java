import com.sun.management.OperatingSystemMXBean;
import java.lang.management.ManagementFactory;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.locks.LockSupport;

public final class WaitStrategyBench {
  private static final List<Strategy> STRATEGIES =
      List.of(Strategy.SPIN, Strategy.YIELD, Strategy.BOUNDED_BACKOFF, Strategy.CONDITION);

  private WaitStrategyBench() {}

  public static void main(String[] args) throws Exception {
    int rounds = 3;
    int signals = 1000;
    int intervalUs = 1000;
    int waiters = 4;
    String output = null;

    for (int i = 0; i < args.length; ++i) {
      switch (args[i]) {
        case "--self-test" -> {
          runSelfTest();
          return;
        }
        case "--rounds" -> rounds = Integer.parseInt(args[++i]);
        case "--signals" -> signals = Integer.parseInt(args[++i]);
        case "--interval-us" -> intervalUs = Integer.parseInt(args[++i]);
        case "--waiters" -> waiters = Integer.parseInt(args[++i]);
        case "--output" -> output = args[++i];
        default -> throw new IllegalArgumentException("unknown argument: " + args[i]);
      }
    }

    if (rounds < 1 || signals < 1 || intervalUs < 1 || waiters < 1) {
      throw new IllegalArgumentException("rounds, signals, interval-us, and waiters must be positive");
    }

    for (Strategy strategy : STRATEGIES) {
      runTrial(strategy, Math.min(waiters, 2), 200, intervalUs, -1);
    }

    List<TrialResult> trials = new ArrayList<>();
    for (int round = 0; round < rounds; ++round) {
      for (int offset = 0; offset < STRATEGIES.size(); ++offset) {
        Strategy strategy = STRATEGIES.get((round + offset) % STRATEGIES.size());
        trials.add(runTrial(strategy, waiters, signals, intervalUs, round));
      }
    }

    List<Summary> summaries = new ArrayList<>();
    for (Strategy strategy : STRATEGIES) {
      List<TrialResult> selected =
          trials.stream().filter(result -> result.strategy == strategy).toList();
      summaries.add(Summary.from(strategy, selected));
    }

    String json = toJson(rounds, signals, intervalUs, waiters, trials, summaries);
    if (output != null) {
      Path path = Path.of(output).toAbsolutePath();
      Path parent = path.getParent();
      if (parent != null) {
        Files.createDirectories(parent);
      }
      Files.writeString(path, json + System.lineSeparator(), StandardCharsets.UTF_8);
    }

    System.out.printf(Locale.ROOT,
        "strategy,p50_us,p95_us,p99_us,max_us,process_cpu_percent,observed_signals%n");
    for (Summary summary : summaries) {
      System.out.printf(Locale.ROOT, "%s,%.3f,%.3f,%.3f,%.3f,%.3f,%d%n",
          summary.strategy, summary.p50Us, summary.p95Us, summary.p99Us, summary.maxUs,
          summary.processCpuPercent, summary.observedSignals);
    }
  }

  private static void runSelfTest() throws Exception {
    for (Strategy strategy : STRATEGIES) {
      TrialResult result = runTrial(strategy, 1, 32, 1000, -2);
      int minimumObserved = strategy == Strategy.BOUNDED_BACKOFF ? 1 : 30;
      if (result.observedSignals < minimumObserved) {
        throw new AssertionError(strategy + " missed too many wakes: " + result.observedSignals);
      }
      if (!Double.isFinite(result.p95Us) || result.p95Us < 0.0) {
        throw new AssertionError(strategy + " produced invalid latency data");
      }

      WakeGate gate = new WakeGate();
      long initial = gate.generation();
      gate.publish();
      long observed = gate.await(initial, strategy);
      if (observed != initial + 1) {
        throw new AssertionError(strategy + " lost a wake published before await");
      }
    }
    System.out.println("self-test: PASS");
  }

  private static TrialResult runTrial(Strategy strategy, int waiterCount, int signalCount,
      int intervalUs, int round) throws Exception {
    WakeGate gate = new WakeGate();
    AtomicBoolean stop = new AtomicBoolean(false);
    CountDownLatch ready = new CountDownLatch(waiterCount);
    CountDownLatch startGate = new CountDownLatch(1);
    List<Long> latencies = Collections.synchronizedList(new ArrayList<>());
    List<Thread> threads = new ArrayList<>();

    for (int i = 0; i < waiterCount; ++i) {
      Thread thread = Thread.ofPlatform()
          .name(strategy.name().toLowerCase(Locale.ROOT) + "-waiter-" + i)
          .daemon(true)
          .start(() -> {
            ready.countDown();
            try {
              startGate.await();
            } catch (InterruptedException interrupted) {
              Thread.currentThread().interrupt();
              return;
            }
            long observed = gate.generation();
            while (!stop.get()) {
              try {
                observed = gate.await(observed, strategy);
              } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                return;
              }
              if (stop.get()) {
                return;
              }
              long published = gate.publishedNanos();
              latencies.add(Math.max(0L, System.nanoTime() - published));
            }
          });
      threads.add(thread);
    }

    ready.await();
    long processCpuStart = processCpuNanos();
    long trialStart = System.nanoTime();
    startGate.countDown();
    long nextSignalNanos = trialStart;
    for (int i = 0; i < signalCount; ++i) {
      nextSignalNanos += intervalUs * 1000L;
      while (System.nanoTime() < nextSignalNanos) {
        Thread.onSpinWait();
      }
      gate.publish();
    }
    LockSupport.parkNanos(2_000_000L);
    stop.set(true);
    gate.publish();
    for (Thread thread : threads) {
      thread.join(2000L);
    }
    long elapsed = System.nanoTime() - trialStart;
    long processCpu = processCpuNanos() - processCpuStart;

    long[] values;
    synchronized (latencies) {
      values = latencies.stream().mapToLong(Long::longValue).toArray();
    }
    Arrays.sort(values);
    double processCpuPercent =
        processCpu > 0 && elapsed > 0 ? 100.0 * processCpu / elapsed : Double.NaN;
    return new TrialResult(strategy, round, signalCount, values.length, elapsed / 1000.0,
        percentile(values, 0.50), percentile(values, 0.95), percentile(values, 0.99),
        percentile(values, 1.0), processCpuPercent);
  }

  private static long processCpuNanos() {
    OperatingSystemMXBean bean =
        (OperatingSystemMXBean) ManagementFactory.getOperatingSystemMXBean();
    return bean.getProcessCpuTime();
  }

  private static double percentile(long[] sorted, double percentile) {
    if (sorted.length == 0) {
      return Double.NaN;
    }
    int rank = Math.max(1, (int) Math.ceil(percentile * sorted.length));
    return sorted[Math.min(sorted.length - 1, rank - 1)] / 1000.0;
  }

  private static String toJson(int rounds, int signals, int intervalUs, int waiters,
      List<TrialResult> trials, List<Summary> summaries) {
    StringBuilder out = new StringBuilder(8192);
    out.append("{\n");
    out.append("  \"schema_version\": 1,\n");
    out.append("  \"generated_utc\": \"").append(Instant.now()).append("\",\n");
    out.append("  \"scope\": \"host-only wait-strategy microbenchmark; not a device FPS claim\",\n");
    out.append("  \"environment\": {\n");
    out.append("    \"os\": \"").append(escape(System.getProperty("os.name"))).append("\",\n");
    out.append("    \"arch\": \"").append(escape(System.getProperty("os.arch"))).append("\",\n");
    out.append("    \"java_version\": \"").append(escape(System.getProperty("java.version")))
        .append("\",\n");
    out.append("    \"available_processors\": ").append(Runtime.getRuntime().availableProcessors())
        .append("\n");
    out.append("  },\n");
    out.append("  \"parameters\": {\n");
    out.append("    \"rounds\": ").append(rounds).append(",\n");
    out.append("    \"signals_per_round\": ").append(signals).append(",\n");
    out.append("    \"publish_interval_us\": ").append(intervalUs).append(",\n");
    out.append("    \"waiters\": ").append(waiters).append("\n");
    out.append("  },\n");
    out.append("  \"trials\": [\n");
    for (int i = 0; i < trials.size(); ++i) {
      TrialResult result = trials.get(i);
      out.append("    {\"strategy\": \"").append(result.strategy).append("\", ")
          .append("\"round\": ").append(result.round).append(", ")
          .append("\"signals\": ").append(result.signals).append(", ")
          .append("\"observed_signals\": ").append(result.observedSignals).append(", ")
          .append("\"p50_us\": ").append(number(result.p50Us)).append(", ")
          .append("\"p95_us\": ").append(number(result.p95Us)).append(", ")
          .append("\"p99_us\": ").append(number(result.p99Us)).append(", ")
          .append("\"max_us\": ").append(number(result.maxUs)).append(", ")
          .append("\"process_cpu_percent\": ").append(number(result.processCpuPercent))
          .append("}");
      if (i + 1 != trials.size()) {
        out.append(',');
      }
      out.append('\n');
    }
    out.append("  ],\n");
    out.append("  \"summary\": [\n");
    for (int i = 0; i < summaries.size(); ++i) {
      Summary summary = summaries.get(i);
      out.append("    {\"strategy\": \"").append(summary.strategy).append("\", ")
          .append("\"median_p50_us\": ").append(number(summary.p50Us)).append(", ")
          .append("\"median_p95_us\": ").append(number(summary.p95Us)).append(", ")
          .append("\"median_p99_us\": ").append(number(summary.p99Us)).append(", ")
          .append("\"median_max_us\": ").append(number(summary.maxUs)).append(", ")
          .append("\"median_process_cpu_percent\": ")
          .append(number(summary.processCpuPercent)).append(", ")
          .append("\"observed_signals\": ").append(summary.observedSignals).append("}");
      if (i + 1 != summaries.size()) {
        out.append(',');
      }
      out.append('\n');
    }
    out.append("  ]\n");
    out.append("}\n");
    return out.toString();
  }

  private static String number(double value) {
    if (!Double.isFinite(value)) {
      return "null";
    }
    return String.format(Locale.ROOT, "%.3f", value);
  }

  private static String escape(String value) {
    return value.replace("\\", "\\\\").replace("\"", "\\\"");
  }

  private enum Strategy {
    SPIN,
    YIELD,
    BOUNDED_BACKOFF,
    CONDITION
  }

  private static final class WakeGate {
    private final Object monitor = new Object();
    private volatile Wake wake = new Wake(0, System.nanoTime());

    long generation() {
      return wake.generation;
    }

    long publishedNanos() {
      return wake.publishedNanos;
    }

    void publish() {
      synchronized (monitor) {
        wake = new Wake(wake.generation + 1, System.nanoTime());
        monitor.notifyAll();
      }
    }

    long await(long observed, Strategy strategy) throws InterruptedException {
      if (strategy == Strategy.CONDITION) {
        synchronized (monitor) {
          while (wake.generation == observed) {
            monitor.wait();
          }
          return wake.generation;
        }
      }

      int spins = 0;
      while (wake.generation == observed) {
        switch (strategy) {
          case SPIN -> Thread.onSpinWait();
          case YIELD -> Thread.yield();
          case BOUNDED_BACKOFF -> {
            if (spins < 64) {
              Thread.onSpinWait();
              ++spins;
            } else {
              long pause = Math.min(500_000L, 5_000L << Math.min(spins - 64, 7));
              LockSupport.parkNanos(pause);
              ++spins;
            }
          }
          default -> throw new IllegalStateException("unexpected strategy " + strategy);
        }
      }
      return wake.generation;
    }
  }

  private record Wake(long generation, long publishedNanos) {}

  private record TrialResult(Strategy strategy, int round, int signals, int observedSignals,
      double elapsedUs, double p50Us, double p95Us, double p99Us, double maxUs,
      double processCpuPercent) {}

  private record Summary(Strategy strategy, double p50Us, double p95Us, double p99Us,
      double maxUs, double processCpuPercent, int observedSignals) {
    static Summary from(Strategy strategy, List<TrialResult> trials) {
      List<TrialResult> sorted = new ArrayList<>(trials);
      return new Summary(strategy,
          median(sorted, result -> result.p50Us),
          median(sorted, result -> result.p95Us),
          median(sorted, result -> result.p99Us),
          median(sorted, result -> result.maxUs),
          median(sorted, result -> result.processCpuPercent),
          sorted.stream().mapToInt(result -> result.observedSignals).sum());
    }

    private static double median(List<TrialResult> trials,
        java.util.function.ToDoubleFunction<TrialResult> extractor) {
      double[] values = trials.stream().mapToDouble(extractor).sorted().toArray();
      int middle = values.length / 2;
      if ((values.length & 1) == 1) {
        return values[middle];
      }
      return (values[middle - 1] + values[middle]) / 2.0;
    }
  }
}
