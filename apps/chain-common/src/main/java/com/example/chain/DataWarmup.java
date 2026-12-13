package com.example.chain;

import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.stereotype.Component;

/**
 * Runs the data load during startup, with a hard deadline.
 *
 * <p>Why an {@link ApplicationRunner}: runners execute after the Spring context and the web server
 * have started. Spring sets liveness to CORRECT before the runners and readiness to
 * ACCEPTING_TRAFFIC only after all runners have finished. So the startup probes (liveness) pass
 * within about a minute, and the next container in the pod can start, while readiness stays 503
 * until the data is loaded.
 *
 * <p>Why the deadline: the startup probes only wait for the web server, so Kubernetes doesn't
 * notice a load that hangs. If the load fails or exceeds {@code chain.warmup.timeout}, this
 * runner throws, Spring shuts down, the JVM exits and Kubernetes restarts the container.
 */
@Component
class DataWarmup implements ApplicationRunner {

    private final DataService dataService;
    private final WarmupProperties properties;

    DataWarmup(DataService dataService, WarmupProperties properties) {
        this.dataService = dataService;
        this.properties = properties;
    }

    @Override
    public void run(ApplicationArguments args) {
        // Daemon thread: if the deadline is hit and the load ignores the interrupt (as in HANG
        // mode), this thread must not keep the JVM alive after Spring has shut down.
        ExecutorService executor = Executors.newSingleThreadExecutor(runnable -> {
            Thread thread = new Thread(runnable, "data-warmup");
            thread.setDaemon(true);
            return thread;
        });
        try {
            // Readiness stays REFUSING_TRAFFIC for the whole duration of this call.
            executor.submit(dataService::gatherAndProcess)
                    .get(properties.timeout().toMillis(), TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            throw new IllegalStateException(
                    "Data warm-up did not finish within " + properties.timeout(), e);
        } catch (ExecutionException e) {
            throw new IllegalStateException("Data warm-up failed", e.getCause());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("Data warm-up interrupted", e);
        } finally {
            executor.shutdownNow();
        }
    }
}
