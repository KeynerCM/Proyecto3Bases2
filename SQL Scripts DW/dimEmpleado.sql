CREATE TABLE dbo.DimEmpleado (
    empleado_sk      INT IDENTITY(1,1) NOT NULL,
    staff_id         INT           NOT NULL,   -- llave de negocio
    nombre_completo  VARCHAR(101)  NOT NULL,   -- 50 + ' ' + 50
    email            VARCHAR(255)  NULL,
    phone            VARCHAR(25)   NULL,
    activo           VARCHAR(10)   NOT NULL,   -- 'Activo' / 'Inactivo' (legible en el reporte)
    tienda           VARCHAR(255)  NULL,       -- nombre de la tienda donde trabaja
    nombre_gerente   VARCHAR(101)  NULL,       -- nombre completo del jefe (NULL si no tiene)
    CONSTRAINT PK_DimEmpleado PRIMARY KEY CLUSTERED (empleado_sk)
);
CREATE UNIQUE INDEX UX_DimEmpleado_staff_id ON dbo.DimEmpleado (staff_id);
GO