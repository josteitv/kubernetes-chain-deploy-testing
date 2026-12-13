package com.example.chain;

import java.time.Duration;
import java.util.Map;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/** Builds {@link ChainResponse}s and calls the next service in the chain. */
@Component
public class ChainInfo {

    private static final ParameterizedTypeReference<Map<String, Object>> JSON_OBJECT =
            new ParameterizedTypeReference<>() { };

    private final String service;
    private final String version;
    private final String pod;
    private final DataService dataService;

    ChainInfo(@Value("${spring.application.name}") String service,
              @Value("${APP_VERSION:dev}") String version,
              @Value("${HOSTNAME:local}") String pod,
              DataService dataService) {
        this.service = service;
        this.version = version;
        this.pod = pod;
        this.dataService = dataService;
    }

    public ChainResponse response(Map<String, Object> downstream) {
        return new ChainResponse(service, version, pod, dataService.loadedAt(), downstream);
    }

    /**
     * Client for the next service. Short timeouts: it runs in the same pod, so anything slower
     * means it is broken, and the caller should fail fast instead of piling up requests.
     */
    public static RestClient downstreamClient(String baseUrl) {
        SimpleClientHttpRequestFactory factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(Duration.ofSeconds(1));
        factory.setReadTimeout(Duration.ofSeconds(5));
        return RestClient.builder().baseUrl(baseUrl).requestFactory(factory).build();
    }

    public static Map<String, Object> callChain(RestClient client) {
        return client.get().uri("/api/chain").retrieve().body(JSON_OBJECT);
    }
}
