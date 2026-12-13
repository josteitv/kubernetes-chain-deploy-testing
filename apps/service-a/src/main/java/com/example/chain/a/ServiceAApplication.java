package com.example.chain.a;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/**
 * service-a: Entrypoint of the chain. The only service that receives traffic from outside the pod; calls service-b.
 *
 * <p>Scans all of com.example.chain, so the shared beans from chain-common (DataService,
 * DataWarmup, ChainInfo, WarmupProperties) are picked up.
 */
@SpringBootApplication(scanBasePackages = "com.example.chain")
@ConfigurationPropertiesScan("com.example.chain")
public class ServiceAApplication {

    public static void main(String[] args) {
        SpringApplication.run(ServiceAApplication.class, args);
    }
}
