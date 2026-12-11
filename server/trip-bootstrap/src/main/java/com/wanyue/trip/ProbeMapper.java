package com.wanyue.trip;

import org.apache.ibatis.annotations.Delete;
import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Select;

@Mapper
interface ProbeMapper {
    @Insert("INSERT INTO poc_probe(marker) VALUES(#{marker})")
    void insert(String marker);

    @Select("SELECT COUNT(*) FROM poc_probe WHERE marker = #{marker}")
    int count(String marker);

    @Delete("DELETE FROM poc_probe WHERE marker = #{marker}")
    void delete(String marker);
}
