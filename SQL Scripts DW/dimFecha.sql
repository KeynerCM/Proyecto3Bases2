CREATE TABLE dbo.DimFecha (
    fecha_key      INT          NOT NULL,  -- AAAAMMDD
    fecha          DATE         NULL,      -- NULL solo en el miembro desconocido
    dia            TINYINT      NULL,
    dia_semana     TINYINT      NULL,      -- 1 = Lunes ... 7 = Domingo
    nombre_dia     VARCHAR(15)  NOT NULL,
    semana_anio    TINYINT      NULL,
    mes            TINYINT      NULL,
    nombre_mes     VARCHAR(15)  NOT NULL,
    trimestre      TINYINT      NULL,
    nombre_trimestre VARCHAR(10) NOT NULL, -- 'T1'...'T4'
    anio           SMALLINT     NULL,
    anio_mes       VARCHAR(7)   NOT NULL,  -- '2017-03', útil para ordenar ejes
    es_fin_semana  BIT          NULL,
    CONSTRAINT PK_DimFecha PRIMARY KEY CLUSTERED (fecha_key)
);
GO