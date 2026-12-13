package com.example.chain;

import java.time.Instant;
import java.util.Map;

/**
 * What each service returns from GET /api/chain. service-a's answer contains service-b's, which
 * contains service-c's, so one call shows the whole chain:
 *
 * <pre>
 * { "service": "service-a", "version": "1.2.0", "pod": "chain-green-7d9f-abcde", ...,
 *   "downstream": { "service": "service-b", ..., "downstream": { "service": "service-c", ... } } }
 * </pre>
 *
 * <p>The smoke test checks that all three report the same pod (the chain never leaves the pod)
 * and the same version (no mixed releases).
 *
 * @param service    name of the answering service
 * @param version    image version, from APP_VERSION (set in the Dockerfile)
 * @param pod        pod name; every container in a pod has the same HOSTNAME
 * @param loadedAt   when this service finished loading its data
 * @param downstream the next service's answer, or null for the last service
 */
public record ChainResponse(
        String service,
        String version,
        String pod,
        Instant loadedAt,
        Map<String, Object> downstream) {
}
