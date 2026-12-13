package com.example.chain.a;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.client.RestClient;

import com.example.chain.ChainInfo;
import com.example.chain.ChainResponse;

/** GET /api/chain: calls service-b and returns its answer wrapped in this service's own. */
@RestController
class ChainController {

    private final ChainInfo chainInfo;
    private final RestClient serviceB;

    ChainController(ChainInfo chainInfo, @Value("${service.b.url}") String serviceBUrl) {
        this.chainInfo = chainInfo;
        // service.b.url is http://localhost:8090: always the service-b in this pod.
        this.serviceB = ChainInfo.downstreamClient(serviceBUrl);
    }

    @GetMapping("/api/chain")
    ChainResponse chain() {
        // If service-b fails, this throws and the caller gets a 500, which the smoke test and
        // the node-upgrade monitor count as a failure.
        return chainInfo.response(ChainInfo.callChain(serviceB));
    }
}
