package com.example.chain.b;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.client.RestClient;

import com.example.chain.ChainInfo;
import com.example.chain.ChainResponse;

/** GET /api/chain: calls service-c and returns its answer wrapped in this service's own. */
@RestController
class ChainController {

    private final ChainInfo chainInfo;
    private final RestClient serviceC;

    ChainController(ChainInfo chainInfo, @Value("${service.c.url}") String serviceCUrl) {
        this.chainInfo = chainInfo;
        // service.c.url is http://localhost:8100: always the service-c in this pod.
        this.serviceC = ChainInfo.downstreamClient(serviceCUrl);
    }

    @GetMapping("/api/chain")
    ChainResponse chain() {
        // If service-c fails, this throws and the caller gets a 500, which the smoke test and
        // the node-upgrade monitor count as a failure.
        return chainInfo.response(ChainInfo.callChain(serviceC));
    }
}
