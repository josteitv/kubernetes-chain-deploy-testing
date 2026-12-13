package com.example.chain.c;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

import com.example.chain.ChainInfo;
import com.example.chain.ChainResponse;

/** GET /api/chain: end of the chain, answers without calling anything else. */
@RestController
class ChainController {

    private final ChainInfo chainInfo;

    ChainController(ChainInfo chainInfo) {
        this.chainInfo = chainInfo;
    }

    @GetMapping("/api/chain")
    ChainResponse chain() {
        return chainInfo.response(null);
    }
}
