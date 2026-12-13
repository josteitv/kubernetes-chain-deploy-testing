package com.example.chain;

import java.time.Duration;
import java.time.Instant;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

/**
 * Simulates the slow "gather and process data" step of the real services.
 *
 * <p>It only waits, logging its progress, so you can follow a pod's warm-up with
 * {@code kubectl logs}. The failure modes let you test what happens when a release can't start.
 */
@Service
public class DataService {

    private static final Logger log = LoggerFactory.getLogger(DataService.class);
    private static final Duration STEP = Duration.ofSeconds(10);

    private final WarmupProperties properties;
    private volatile Instant loadedAt;

    public DataService(WarmupProperties properties) {
        this.properties = properties;
    }

    public void gatherAndProcess() {
        Duration total = properties.duration();
        log.info("Data load started: duration {}, timeout {}, mode {}",
                total, properties.timeout(), properties.mode());

        if (properties.mode() == WarmupProperties.Mode.HANG) {
            hangForever();
        }

        // FAIL mode loads until halfway and then throws, so a failing release still spends
        // some time "loading" first, like a real load that breaks partway through. Stopping
        // at a fixed point (instead of checking between sleeps) makes it fail for any
        // duration, also one shorter than STEP.
        boolean fail = properties.mode() == WarmupProperties.Mode.FAIL;
        Duration stopAt = fail ? total.dividedBy(2) : total;

        Instant start = Instant.now();
        Duration elapsed = Duration.ZERO;
        while (elapsed.compareTo(stopAt) < 0) {
            Duration remaining = stopAt.minus(elapsed);
            sleep(remaining.compareTo(STEP) < 0 ? remaining : STEP);
            elapsed = Duration.between(start, Instant.now());
            log.info("Loading data: {}s of {}s", elapsed.toSeconds(), total.toSeconds());
        }

        if (fail) {
            throw new IllegalStateException("Simulated data load failure (CHAIN_WARMUP_MODE=FAIL)");
        }

        loadedAt = Instant.now();
        log.info("Data load finished");
    }

    /** When the data finished loading, or null while still loading. */
    public Instant loadedAt() {
        return loadedAt;
    }

    private static void sleep(Duration duration) {
        try {
            Thread.sleep(duration);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("Data load interrupted", e);
        }
    }

    /** Like a load stuck on a dead connection: ignores interrupts and never returns. */
    @SuppressWarnings("InfiniteLoopStatement")
    private static void hangForever() {
        log.warn("Simulating a hung data load (CHAIN_WARMUP_MODE=HANG)");
        while (true) {
            try {
                Thread.sleep(Duration.ofMinutes(1));
            } catch (InterruptedException ignored) {
                // A real stuck load often doesn't react to interrupts either.
            }
        }
    }
}
