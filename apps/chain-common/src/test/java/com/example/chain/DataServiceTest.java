package com.example.chain;

import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

import java.time.Duration;

import org.junit.jupiter.api.Test;

/** Fast checks of the simulated load, without starting Spring. */
class DataServiceTest {

    @Test
    void normalLoadFinishesAndRecordsTime() {
        DataService service = new DataService(properties(WarmupProperties.Mode.NORMAL));
        assertNull(service.loadedAt());

        service.gatherAndProcess();

        assertNotNull(service.loadedAt());
    }

    @Test
    void failModeThrowsAndNeverReportsLoaded() {
        DataService service = new DataService(properties(WarmupProperties.Mode.FAIL));

        assertThrows(IllegalStateException.class, service::gatherAndProcess);
        assertNull(service.loadedAt());
    }

    @Test
    void warmupGivesUpAfterTimeoutWhenLoadHangs() {
        WarmupProperties hang = new WarmupProperties(
                Duration.ofMillis(200), Duration.ofMillis(300), WarmupProperties.Mode.HANG);
        DataWarmup warmup = new DataWarmup(new DataService(hang), hang);

        assertThrows(IllegalStateException.class, () -> warmup.run(null));
    }

    private static WarmupProperties properties(WarmupProperties.Mode mode) {
        return new WarmupProperties(Duration.ofMillis(200), Duration.ofSeconds(5), mode);
    }
}
