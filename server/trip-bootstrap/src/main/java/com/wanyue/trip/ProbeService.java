package com.wanyue.trip;

import java.util.UUID;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Profile("poc")
class ProbeService {
    private final ProbeMapper mapper;

    ProbeService(ProbeMapper mapper) {
        this.mapper = mapper;
    }

    @Transactional
    public void verifyDatabase() {
        String marker = UUID.randomUUID().toString();
        mapper.insert(marker);
        if (mapper.count(marker) != 1) {
            throw new IllegalStateException("PoC database read-back failed");
        }
        mapper.delete(marker);
    }
}
