package com.example.chain.c;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/**
 * service-c: End of the chain. Called by service-b in the same pod.
 *
 * <p>Scans all of com.example.chain, so the shared beans from chain-common (DataService,
 * DataWarmup, ChainInfo, WarmupProperties) are picked up.
 */
@SpringBootApplication(scanBasePackages = "com.example.chain")
@ConfigurationPropertiesScan("com.example.chain")
public class ServiceCApplication {

    public static void main(String[] args) {
        SpringApplication.run(ServiceCApplication.class, args);
    }
}
