package com.example.chain;

import java.time.Duration;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;

/**
 * Settings for the simulated data load. All can be set with environment variables, e.g.
 * CHAIN_WARMUP_DURATION=2m, CHAIN_WARMUP_TIMEOUT=5m, CHAIN_WARMUP_MODE=HANG.
 *
 * @param duration how long the simulated load takes. 2 minutes: long enough to see the
 *                 ordering, probes and PDB at work, short enough for quick test rounds.
 * @param timeout  hard deadline for the load; the app exits if it is exceeded. Must be larger
 *                 than duration, otherwise every start fails.
 * @param mode     NORMAL, or a failure to test how Kubernetes and Argo CD react:
 *                 FAIL (the load throws halfway through) or HANG (the load never finishes,
 *                 so the timeout kicks in).
 */
@ConfigurationProperties("chain.warmup")
public record WarmupProperties(
        @DefaultValue("2m") Duration duration,
        @DefaultValue("5m") Duration timeout,
        @DefaultValue("NORMAL") Mode mode) {

    public enum Mode { NORMAL, FAIL, HANG }
}
